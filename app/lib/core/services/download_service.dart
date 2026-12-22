import 'dart:async';

import '../constants/app_constants.dart';
import '../contracts/cookie_store.dart';
import '../contracts/download_engine.dart';
import '../contracts/file_store.dart';
import '../contracts/http_client.dart';
import '../error/error_taxonomy.dart';
import '../models/download_item.dart';
import '../providers/downloads_provider.dart';
import '../utils/file_name_utils.dart';
import 'blob_handler.dart';

/// A file the web view was asked to download.
class DownloadSource {
  const DownloadSource({
    required this.url,
    this.fileName,
    this.mimeType,
    this.contentLength,
    this.method = 'GET',
    this.userAgent,
    this.referer,
  });

  final Uri url;

  /// The name the server (`Content-Disposition`) or the page suggested.
  final String? fileName;
  final String? mimeType;

  /// The size the server announced, or null when it did not.
  final int? contentLength;

  /// `GET` for a link. A form can post, which cannot be downloaded here.
  final String method;

  /// The web view's user agent, for the request.
  final String? userAgent;

  /// The page the download was started from.
  final Uri? referer;
}

/// Starts downloads, sends each one down the right path, and keeps the list.
///
/// Three paths, by the kind of address:
///
/// 1. **Background** (`background_downloader`, through [DownloadEngine]) for
///    every `https` file, signed in or not: it carries on with the app in the
///    background, and pauses and resumes when the server allows it. The
///    request carries the web view's cookies, user agent and referer.
/// 2. **Foreground**, in Dart, with no pause, only for an `http` address on
///    iPhone, where the background transfer service needs `https`.
/// 3. **Blob** for `blob:` and `data:` addresses, read out of the page by
///    script (see `blobCaptureScript`), at most
///    [AppConstants.blobCeilingBytes].
///
/// A POST, an HLS or DASH stream and any other kind of address raise a
/// [DownloadException] with [DownloadFailure.notSupported]; nothing is
/// started.
class DownloadService {
  DownloadService({
    required this._engine,
    required this._cookies,
    required this._http,
    required this._files,
    required this._downloads,
    required this.isIos,
    this._userAgent,
    this._requestBlob,
    this._confirmResend,
    this._requestResend,
    this._confirm,
    this._onResendFailed,
    this._ensureNotifications,
    DateTime Function()? clock,
    this._idGenerator,
  }) : _clock = clock ?? DateTime.now;

  final DownloadEngine _engine;
  final CookieStore _cookies;
  final ProgressHttpClient _http;
  final FileStore _files;
  final DownloadsProvider _downloads;

  /// Whether this is an iPhone, which decides where `http` downloads go.
  final bool isIos;
  final String? Function()? _userAgent;

  /// Asks the page to send the blob at an address (the script's
  /// `__tahorBlobFetch`); null where the engine cannot.
  final Future<void> Function(Uri url, String? fileName)? _requestBlob;

  /// Asks the person whether to save a file. Null where nobody is asked.
  final Future<bool> Function(DownloadPrompt prompt)? _confirm;
  bool _asking = false;

  /// When the person last agreed to send a form again: that yes also covers
  /// the one file the page sends back.
  DateTime? _formApproved;

  /// Asks the person whether a form may be sent again to get its file. Null
  /// where nothing can ask, which makes a file from a form unsupported.
  final Future<bool> Function(DownloadSource source)? _confirmResend;

  /// Asks the page to send the form again and send the answer as a blob (the
  /// script's `__tahorResendForm`).
  final Future<void> Function(Uri url, String? fileName)? _requestResend;

  /// Told when the page could not send the form again.
  final void Function()? _onResendFailed;

  /// Asks to show notifications, which a background download's progress uses.
  /// Called before the first background download of a run; the answer does
  /// not stop the download.
  final Future<void> Function()? _ensureNotifications;
  bool _notificationsAsked = false;
  final DateTime Function() _clock;
  final String Function()? _idGenerator;

  /// The addresses forms were recently sent to by POST, newest last, as the
  /// page script reported them. A download that comes from one of these has
  /// no address that can be asked for again.
  final List<(String, DateTime)> _forms = <(String, DateTime)>[];

  /// How long a form is remembered; the script forgets it at the same time.
  static const Duration formMemory = Duration(minutes: 2);

  static const int _maxForms = 8;

  /// The folder, in the app's own storage, of files this service writes.
  static const String namespace = 'downloads';

  /// The longest a foreground download may take.
  static const Duration foregroundTimeout = Duration(minutes: 5);

  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];
  final Set<String> _cancelled = <String>{};
  int _counter = 0;

  late final BlobHandler _blobs = BlobHandler(
    files: _files,
    onStart: _onBlobStart,
    onResult: _onBlobResult,
  );

  /// Starts listening to the engine and deletes what an earlier run left
  /// half-received. Call once.
  void start() {
    unawaited(_deleteLeftovers());
    unawaited(_reconcile());
    _subscriptions
      ..add(_engine.statuses.listen(_onStatus))
      ..add(
        _engine.progress.listen(
          (EngineProgress p) =>
              _downloads.reportProgress(p.id, p.receivedBytes, p.totalBytes),
        ),
      );
  }

  /// A background download that is listed as going on but that the engine no
  /// longer has (its records were lost) is marked failed instead of being
  /// left to run forever.
  Future<void> _reconcile() async {
    try {
      for (final DownloadItem item in List<DownloadItem>.of(_downloads.value)) {
        if (item.tier == DownloadTier.background &&
            item.isActive &&
            !await _engine.knows(item.id)) {
          await _fail(item, DownloadFailure.interrupted);
        }
      }
    } on Exception {
      // Left as they were; the engine's reports will correct them.
    }
  }

  Future<void> _deleteLeftovers() async {
    try {
      for (final FileEntry entry in await _files.list(namespace)) {
        if (BlobHandler.isPartKey(entry.key)) {
          await _files.delete(namespace, entry.key);
        }
      }
    } on Exception {
      // Leftovers stay until the next start.
    }
  }

  /// Whether the address is one a form was recently sent to by POST.
  bool wasFormPost(Uri url) {
    final String target = _withoutFragment(url);
    final DateTime now = _clock();
    return _forms.any(
      ((String, DateTime) form) =>
          form.$1 == target && now.difference(form.$2) <= formMemory,
    );
  }

  void _noteForm(String action) {
    final Uri? uri = Uri.tryParse(action);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return;
    }
    _forms
      ..removeWhere(
        ((String, DateTime) form) => _clock().difference(form.$2) > formMemory,
      )
      ..add((_withoutFragment(uri), _clock()));
    while (_forms.length > _maxForms) {
      _forms.removeAt(0);
    }
  }

  static String _withoutFragment(Uri url) =>
      url.hasFragment ? url.replace(fragment: '').toString() : url.toString();

  /// Which path an address takes. Throws [DownloadException] with
  /// [DownloadFailure.notSupported] for what cannot be downloaded.
  static DownloadTier tierFor(
    Uri url, {
    required bool isIos,
    String method = 'GET',
    String? mimeType,
  }) {
    final String scheme = url.scheme.toLowerCase();
    if (scheme == 'blob' || scheme == 'data') {
      return DownloadTier.blob;
    }
    if (method.toUpperCase() != 'GET') {
      throw const DownloadException(
        DownloadFailure.notSupported,
        detail: 'only GET downloads are supported',
      );
    }
    if ((scheme != 'https' && scheme != 'http') || url.host.isEmpty) {
      throw DownloadException(
        DownloadFailure.notSupported,
        detail: 'unsupported scheme $scheme',
      );
    }
    if (isStreamingManifest(url, mimeType)) {
      throw const DownloadException(
        DownloadFailure.notSupported,
        detail: 'streams are not supported',
      );
    }
    return scheme == 'http' && isIos
        ? DownloadTier.foreground
        : DownloadTier.background;
  }

  /// Starts a download and returns its list entry. For a blob or data
  /// address the entry appears when the page starts sending it, so this
  /// returns null.
  ///
  /// [ask] is false when the person has already chosen this file, as when
  /// trying it again. Returns null when they say no.
  Future<DownloadItem?> download(
    DownloadSource source, {
    bool ask = true,
  }) async {
    if (wasFormPost(source.url)) {
      return _downloadFromForm(source);
    }
    final DownloadTier tier = tierFor(
      source.url,
      isIos: isIos,
      method: source.method,
      mimeType: source.mimeType,
    );
    if (tier == DownloadTier.blob) {
      final Future<void> Function(Uri, String?)? request = _requestBlob;
      if (request == null) {
        throw const DownloadException(
          DownloadFailure.notSupported,
          detail: 'no way to read a blob here',
        );
      }
      await request(source.url, source.fileName);
      return null;
    }
    final String wanted = fileNameFor(
      url: source.url,
      suggested: source.fileName,
      mimeType: source.mimeType,
    );
    final int? length = source.contentLength;
    if (ask &&
        !await _ask(
          DownloadPrompt(
            fileName: uniqueFileName(wanted, _downloads.fileNames),
            sizeBytes: length != null && length > 0 ? length : null,
            host: source.url.host,
          ),
        )) {
      return null;
    }
    // Taken only now: another download may have claimed it while asking.
    final String name = uniqueFileName(wanted, _downloads.fileNames);
    final DownloadItem item = DownloadItem(
      id: _newId(),
      url: source.url.toString(),
      fileName: name,
      tier: tier,
      status: DownloadStatus.queued,
      createdAt: _clock(),
      mimeType: normalizeMimeType(source.mimeType),
      totalBytes: length != null && length > 0 ? length : null,
      referer: _webAddress(source.referer),
    );
    await _downloads.put(item);
    final Map<String, String> headers = await _headersFor(
      source.url,
      userAgent: source.userAgent ?? _userAgent?.call(),
      referer: item.referer,
    );
    if (tier == DownloadTier.background) {
      await _askForNotifications();
      await _startBackground(item, headers);
    } else {
      unawaited(_runForeground(item, headers));
    }
    return item;
  }

  /// A file a form answered with. The web view gives the app only the address,
  /// not the method or the fields, so asking for it again would not get the
  /// file. With the person's yes the page sends its form again and passes the
  /// answer on as a blob. Null: nothing is listed until that answer arrives.
  Future<DownloadItem?> _downloadFromForm(DownloadSource source) async {
    final Future<bool> Function(DownloadSource)? confirm = _confirmResend;
    final Future<void> Function(Uri, String?)? resend = _requestResend;
    if (confirm == null || resend == null) {
      throw const DownloadException(
        DownloadFailure.notSupported,
        detail: 'a file from a form cannot be asked for again here',
      );
    }
    if (!await confirm(source)) {
      return null;
    }
    _formApproved = _clock();
    await resend(source.url, source.fileName);
    return null;
  }

  /// Pauses a download whose server allows it.
  Future<void> pause(String id) async {
    final DownloadItem? item = _downloads.byId(id);
    if (item == null || !item.canPause) {
      return;
    }
    if (!await _engine.pause(id)) {
      // The server cannot resume after all: stop offering to pause.
      await _downloads.put(item.copyWith(resumable: false));
    }
  }

  /// Resumes a paused download.
  Future<void> resume(String id) async {
    final DownloadItem? item = _downloads.byId(id);
    if (item == null || !item.canResume) {
      return;
    }
    if (!await _engine.resume(id)) {
      await _fail(item, DownloadFailure.network);
    }
  }

  /// Stops a download that is queued, running or paused.
  Future<void> cancel(String id) async {
    final DownloadItem? item = _downloads.byId(id);
    if (item == null || !item.canCancel) {
      return;
    }
    switch (item.tier) {
      case DownloadTier.background:
        await _engine.cancel(id);
      case DownloadTier.foreground:
        _cancelled.add(id);
      case DownloadTier.blob:
        await _blobs.cancel(_scriptId(id));
    }
    await _downloads.put(
      item.copyWith(status: DownloadStatus.canceled, failure: null),
    );
  }

  /// Starts a failed or canceled download again, in place of the old entry.
  /// Null when it cannot be: a blob has no address to ask again.
  Future<DownloadItem?> retry(String id) async {
    final DownloadItem? item = _downloads.byId(id);
    if (item == null || !item.canRetry) {
      return null;
    }
    final Uri? url = Uri.tryParse(item.url);
    if (url == null) {
      return null;
    }
    await delete(id);
    return download(
      DownloadSource(
        url: url,
        fileName: item.fileName,
        mimeType: item.mimeType,
        referer: item.referer == null ? null : Uri.tryParse(item.referer!),
      ),
      ask: false,
    );
  }

  /// Removes a download from the list, stopping it first when it is running.
  /// A file only the app can see is deleted with it; one in shared storage is
  /// kept unless [deleteFile] is true. False when a file that should have
  /// gone is still there.
  Future<bool> delete(String id, {bool deleteFile = false}) async {
    final DownloadItem? item = _downloads.byId(id);
    if (item == null) {
      return true;
    }
    if (item.isActive) {
      await cancel(id);
    }
    await _downloads.remove(id);
    bool deleted = true;
    final String? saved = item.savedPath;
    if (saved != null && (deleteFile || !item.isInSharedStorage)) {
      try {
        deleted = await _engine.deleteFile(saved);
      } on Exception {
        deleted = false;
      }
    }
    switch (item.tier) {
      case DownloadTier.background:
        await _engine.forget(id);
      case DownloadTier.foreground:
      case DownloadTier.blob:
        try {
          await _files.delete(namespace, storageKeyFor(id, item.fileName));
        } on Exception {
          // The file is gone or cannot be deleted; the entry is removed anyway.
        }
    }
    return deleted;
  }

  /// Handles a message from the page script that sends blobs and answers it
  /// (`ok` or `abort`).
  Future<String> handleBlobMessage(Object? message) async {
    if (message is Map) {
      switch (message['type']) {
        case 'form':
          final Object? action = message['action'];
          if (action is String) {
            _noteForm(action);
          }
          return 'ok';
        case 'noresend':
          _formApproved = null;
          _onResendFailed?.call();
          return 'ok';
      }
    }
    return _blobs.handle(message);
  }

  void dispose() {
    for (final StreamSubscription<Object?> subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  // ---- The background path.

  Future<void> _askForNotifications() async {
    final Future<void> Function()? ask = _ensureNotifications;
    if (ask == null || _notificationsAsked) {
      return;
    }
    _notificationsAsked = true;
    try {
      await ask();
    } on Exception {
      // Without notifications the download still runs.
    }
  }

  Future<void> _startBackground(
    DownloadItem item,
    Map<String, String> headers,
  ) async {
    try {
      await _engine.start(
        DownloadRequest(
          id: item.id,
          url: Uri.parse(item.url),
          fileName: item.fileName,
          headers: headers,
        ),
      );
    } on Exception {
      await _fail(item, DownloadFailure.network);
    }
  }

  Future<void> _onStatus(EngineStatus status) async {
    final DownloadItem? item = _downloads.byId(status.id);
    if (item == null) {
      return;
    }
    final bool terminal =
        status.state == EngineState.completed ||
        status.state == EngineState.failed ||
        status.state == EngineState.canceled;
    // A late report about something that has ended changes nothing.
    if (!item.isActive && !terminal) {
      return;
    }
    final int received = _downloads.progressOf(item.id).value.receivedBytes;
    final int? total = status.totalBytes ?? item.totalBytes;
    switch (status.state) {
      case EngineState.queued:
        await _downloads.put(item.copyWith(status: DownloadStatus.queued));
      case EngineState.running:
        await _downloads.put(
          item.copyWith(
            status: DownloadStatus.running,
            totalBytes: total,
            resumable: status.canResume ?? item.resumable,
          ),
        );
      case EngineState.paused:
        await _downloads.put(
          item.copyWith(
            status: DownloadStatus.paused,
            receivedBytes: received,
            totalBytes: total,
            resumable: true,
          ),
        );
      case EngineState.completed:
        await _downloads.put(
          item.copyWith(
            status: DownloadStatus.completed,
            receivedBytes: total ?? received,
            totalBytes: total,
            savedPath: status.savedPath,
            failure: null,
          ),
        );
      case EngineState.failed:
        await _downloads.put(
          item.copyWith(
            status: DownloadStatus.failed,
            receivedBytes: received,
            failure: status.storageProblem
                ? DownloadFailure.storage
                : (status.httpStatus != null
                      ? DownloadFailure.http
                      : DownloadFailure.network),
          ),
        );
      case EngineState.canceled:
        await _downloads.put(
          item.copyWith(status: DownloadStatus.canceled, failure: null),
        );
    }
  }

  // ---- The foreground path.

  Future<void> _runForeground(
    DownloadItem item,
    Map<String, String> headers,
  ) async {
    await _downloads.put(item.copyWith(status: DownloadStatus.running));
    try {
      final HttpResult result = await _http.getWithProgress(
        Uri.parse(item.url),
        headers: headers,
        timeout: foregroundTimeout,
        maxBytes: AppConstants.foregroundDownloadCeilingBytes,
        onProgress: (int received, int? total) {
          if (!_cancelled.contains(item.id)) {
            _downloads.reportProgress(item.id, received, total);
          }
        },
      );
      if (_cancelled.remove(item.id)) {
        return;
      }
      if (!result.isOk) {
        await _fail(item, DownloadFailure.http);
        return;
      }
      final String key = storageKeyFor(item.id, item.fileName);
      await _files.write(namespace, key, result.bytes);
      final String? path = await _files.pathOf(namespace, key);
      await _downloads.put(
        item.copyWith(
          status: DownloadStatus.completed,
          receivedBytes: result.bytes.length,
          totalBytes: result.bytes.length,
          savedPath: path,
          failure: null,
        ),
      );
    } on DownloadTooLarge {
      if (!_cancelled.remove(item.id)) {
        await _fail(item, DownloadFailure.tooLarge);
      }
    } on StorageError {
      if (!_cancelled.remove(item.id)) {
        await _fail(item, DownloadFailure.storage);
      }
    } on Exception {
      if (!_cancelled.remove(item.id)) {
        await _fail(item, DownloadFailure.network);
      }
    }
  }

  // ---- The blob path.

  String _blobItemId(String scriptId) => 'blob-$scriptId';

  String _scriptId(String itemId) =>
      itemId.startsWith('blob-') ? itemId.substring('blob-'.length) : itemId;

  Future<bool> _ask(DownloadPrompt prompt) async {
    final Future<bool> Function(DownloadPrompt)? confirm = _confirm;
    if (confirm == null) {
      return true;
    }
    // One question at a time: a page cannot stack them.
    if (_asking) {
      return false;
    }
    _asking = true;
    try {
      return await confirm(prompt);
    } finally {
      _asking = false;
    }
  }

  Future<String?> _onBlobStart(BlobStart start) async {
    final String id = _blobItemId(start.id);
    // A page that sends the same id twice must not replace an earlier entry.
    if (_downloads.byId(id) != null) {
      return null;
    }
    final String wanted = fileNameFor(
      url: Uri(scheme: 'blob'),
      suggested: start.name,
      mimeType: start.mimeType,
    );
    final DateTime? approved = _formApproved;
    _formApproved = null;
    // A file over the ceiling is not asked about: it is refused and said so.
    if ((approved == null || _clock().difference(approved) > formMemory) &&
        start.sizeBytes <= AppConstants.blobCeilingBytes) {
      final bool yes = await _ask(
        DownloadPrompt(
          fileName: uniqueFileName(wanted, _downloads.fileNames),
          sizeBytes: start.sizeBytes,
        ),
      );
      if (!yes || _downloads.byId(id) != null) {
        return null;
      }
    }
    final String name = uniqueFileName(wanted, _downloads.fileNames);
    unawaited(
      _downloads.put(
        DownloadItem(
          id: id,
          url: 'blob:',
          fileName: name,
          tier: DownloadTier.blob,
          status: DownloadStatus.running,
          createdAt: _clock(),
          mimeType: start.mimeType,
          totalBytes: start.sizeBytes,
        ),
      ),
    );
    return storageKeyFor(id, name);
  }

  Future<void> _onBlobResult(BlobResult result) async {
    final DownloadItem? item = _downloads.byId(_blobItemId(result.id));
    if (item == null || !item.isActive) {
      return;
    }
    final DownloadFailure? failure = result.failure;
    if (failure != null) {
      await _downloads.put(
        item.copyWith(
          status: DownloadStatus.failed,
          failure: failure,
          totalBytes: result.sizeBytes ?? item.totalBytes,
        ),
      );
      return;
    }
    String? path = result.key == null
        ? null
        : await _files.pathOf(namespace, result.key!);
    if (path != null) {
      try {
        path =
            await _engine.publish(
              path,
              fileName: item.fileName,
              mimeType: item.mimeType,
            ) ??
            path;
      } on Exception {
        // It stays in the app's storage, from where it can still be opened.
      }
    }
    await _downloads.put(
      item.copyWith(
        fileName: _nameOf(path) ?? item.fileName,
        status: DownloadStatus.completed,
        receivedBytes: result.sizeBytes,
        totalBytes: result.sizeBytes,
        savedPath: path,
        failure: null,
      ),
    );
  }

  // ---- Shared.

  /// The name a file in shared storage ended up with: the system renames one
  /// that would replace another.
  static String? _nameOf(String? path) =>
      path != null && path.startsWith('/storage/')
      ? path.substring(path.lastIndexOf('/') + 1)
      : null;

  Future<void> _fail(DownloadItem item, DownloadFailure failure) => _downloads
      .put(item.copyWith(status: DownloadStatus.failed, failure: failure));

  /// The request headers: the web view's cookies for this address, its user
  /// agent and the page it came from. Cookies go only to the address they
  /// belong to; an unreadable cookie store means no cookies.
  Future<Map<String, String>> _headersFor(
    Uri url, {
    String? userAgent,
    String? referer,
  }) async {
    String? cookie;
    try {
      cookie = await _cookies.cookieHeaderFor(url);
    } on Exception {
      cookie = null;
    }
    return <String, String>{
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      if (userAgent != null && userAgent.isNotEmpty) 'User-Agent': userAgent,
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
    };
  }

  /// [uri] as text when it is a web address, otherwise null.
  static String? _webAddress(Uri? uri) =>
      uri != null && (uri.isScheme('http') || uri.isScheme('https'))
      ? uri.toString()
      : null;

  String _newId() =>
      _idGenerator?.call() ??
      'd${_clock().microsecondsSinceEpoch.toRadixString(36)}${_counter++}';
}
