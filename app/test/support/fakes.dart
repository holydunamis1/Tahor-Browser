import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:tahorbrowser/core/contracts/app_info.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/contracts/default_browser.dart';
import 'package:tahorbrowser/core/contracts/cookie_store.dart';
import 'package:tahorbrowser/core/contracts/download_engine.dart';
import 'package:tahorbrowser/core/contracts/external_launcher.dart';
import 'package:tahorbrowser/core/contracts/file_store.dart';
import 'package:tahorbrowser/core/contracts/fullscreen.dart';
import 'package:tahorbrowser/core/contracts/incoming_links.dart';
import 'package:tahorbrowser/core/contracts/key_value_store.dart';
import 'package:tahorbrowser/core/contracts/local_database.dart';
import 'package:tahorbrowser/core/contracts/pdf_viewer.dart';
import 'package:tahorbrowser/core/contracts/permissions.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/contracts/share.dart';

/// A [KeyValueStore] in memory, with switches to simulate storage trouble.
class FakeKeyValueStore implements KeyValueStore {
  FakeKeyValueStore([Map<String, Object>? initial])
    : data = <String, Object>{...?initial};

  final Map<String, Object> data;
  bool failed = false;

  @override
  bool get hasFailed => failed;

  @override
  Future<String?> getString(String key) async =>
      data[key] is String ? data[key] as String : null;

  @override
  Future<void> setString(String key, String value) async => data[key] = value;

  @override
  Future<int?> getInt(String key) async =>
      data[key] is int ? data[key] as int : null;

  @override
  Future<void> setInt(String key, int value) async => data[key] = value;

  @override
  Future<bool?> getBool(String key) async =>
      data[key] is bool ? data[key] as bool : null;

  @override
  Future<void> setBool(String key, bool value) async => data[key] = value;

  @override
  Future<Map<String, Object?>?> getJson(String key) async {
    final Object? value = data[key];
    if (value is! String) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(value);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// Like the real store, JSON is kept as text.
  @override
  Future<void> setJson(String key, Map<String, Object?> value) async =>
      data[key] = jsonEncode(value);

  @override
  Future<void> remove(String key) async => data.remove(key);
}

/// A [BrowserEngine] that records what it is asked to do.
class FakeBrowserEngine implements BrowserEngine {
  final List<Set<String>> cleared = <Set<String>>[];

  @override
  Future<void> clearIncognitoData(Set<String> hosts) async {
    if (failClearing) {
      throw const FormatException('cannot');
    }
    cleared.add(<String>{...hosts});
  }

  bool failClearing = false;

  final List<String> calls = <String>[];
  final List<TabViewConfig> builtConfigs = <TabViewConfig>[];
  NavigationPolicy? policy;
  TabEventSink? lastSink;

  @override
  void setNavigationPolicy(NavigationPolicy policy) => this.policy = policy;

  /// The host last given to [setHost].
  EngineHost? host;

  @override
  void setHost(EngineHost? host) => this.host = host;

  @override
  Future<void> forgetCertificateDecisions(String tabId) async =>
      calls.add('forgetCertificates $tabId');

  @override
  Widget buildTab(TabViewConfig config, TabEventSink sink) {
    builtConfigs.add(config);
    lastSink = sink;
    return SizedBox(key: ValueKey<String>('view-${config.tabId}'));
  }

  @override
  Future<void> load(String tabId, Uri uri) async =>
      calls.add('load $tabId $uri');

  @override
  Future<void> goBack(String tabId) async => calls.add('back $tabId');

  @override
  Future<void> goForward(String tabId) async => calls.add('forward $tabId');

  @override
  Future<void> reload(String tabId) async => calls.add('reload $tabId');

  @override
  Future<void> stop(String tabId) async => calls.add('stop $tabId');

  @override
  Future<void> findAll(String tabId, String query) async =>
      calls.add('findAll $tabId $query');

  @override
  Future<void> findNext(String tabId, {required bool forward}) async =>
      calls.add('findNext $tabId $forward');

  @override
  Future<void> clearMatches(String tabId) async =>
      calls.add('clearMatches $tabId');

  @override
  Future<void> printPage(String tabId) async => calls.add('print $tabId');

  /// What [backForwardList] returns.
  List<HistoryEntry> history = const <HistoryEntry>[];

  @override
  Future<List<HistoryEntry>> backForwardList(String tabId) async => history;

  @override
  Future<void> goToIndex(String tabId, int index) async =>
      calls.add('goToIndex $tabId $index');

  @override
  Future<void> dispose(String tabId) async {
    calls.add('dispose $tabId');
    live.remove(tabId);
  }

  /// Tabs the fake treats as having a live view. Tests add to it.
  final Set<String> live = <String>{};

  /// What [saveState] returns per tab; a missing tab gives null.
  final Map<String, Uint8List> states = <String, Uint8List>{};

  /// What [evaluate] returns per tab.
  final Map<String, Object?> evaluated = <String, Object?>{};

  /// The scripts that were run, as `tabId: script`.
  final List<String> scripts = <String>[];

  /// What [takeThumbnail] returns per tab.
  final Map<String, Uint8List> thumbnails = <String, Uint8List>{};

  /// Makes [saveState] throw, as a plugin can.
  bool failSaveState = false;

  @override
  bool appliesContentRules = true;

  /// The rules last given to [setContentRules].
  ContentRules contentRules = ContentRules.none;

  /// How many times [setContentRules] was called.
  int contentRulesCalls = 0;

  /// The resolver last given to [setSiteBehaviorResolver].
  SiteBehaviorResolver? siteBehaviorResolver;

  @override
  void setSiteBehaviorResolver(SiteBehaviorResolver? resolver) =>
      siteBehaviorResolver = resolver;

  /// The tabs [refreshSiteBehavior] was asked about, in order. Kept apart from
  /// [calls] because a settings change makes the app ask on its own.
  final List<String> refreshed = <String>[];

  @override
  Future<void> refreshSiteBehavior(String tabId) async => refreshed.add(tabId);

  /// The page script provider last given to [setPageScripts].
  PageScriptProvider? pageScripts;

  @override
  Future<void> setContentRules(ContentRules rules) async {
    contentRules = rules;
    contentRulesCalls++;
  }

  @override
  void setPageScripts(PageScriptProvider? provider) => pageScripts = provider;

  @override
  bool isLive(String tabId) => live.contains(tabId);

  @override
  Future<Uint8List?> saveState(String tabId) async {
    calls.add('saveState $tabId');
    if (failSaveState) {
      throw StateError('plugin failed');
    }
    return states[tabId];
  }

  @override
  Future<Object?> evaluate(String tabId, String script) async {
    scripts.add('$tabId: $script');
    return evaluated[tabId];
  }

  @override
  Future<Uint8List?> takeThumbnail(String tabId) async => thumbnails[tabId];
}

/// An [ExternalLauncher] that records what it is asked to open.
class FakeLauncher implements ExternalLauncher {
  final List<Uri> systemBrowser = <Uri>[];
  final List<Uri> apps = <Uri>[];
  final List<(String, String?)> files = <(String, String?)>[];

  @override
  Future<bool> openInSystemBrowser(Uri uri) async {
    systemBrowser.add(uri);
    return true;
  }

  @override
  Future<bool> openExternalApp(Uri uri) async {
    apps.add(uri);
    return true;
  }

  @override
  Future<bool> openFile(String path, {String? mimeType}) async {
    files.add((path, mimeType));
    return true;
  }
}

/// A [Share] that records what it is asked to share.
class FakeShare implements Share {
  final List<(Uri, String?)> shared = <(Uri, String?)>[];

  @override
  Future<void> shareUrl(Uri url, {String? title}) async =>
      shared.add((url, title));

  final List<(String, String?)> sharedFiles = <(String, String?)>[];

  @override
  Future<void> shareFile(String path, {String? mimeType}) async =>
      sharedFiles.add((path, mimeType));
}

class FakeAppInfo implements AppInfo {
  @override
  String get version => '0.1.0';

  @override
  String get buildNumber => '1';
}

/// A [FileStore] in memory. Set [failWrites] or [failReads] to make it throw.
class FakeFileStore implements FileStore {
  final Map<String, Map<String, Uint8List>> data =
      <String, Map<String, Uint8List>>{};
  bool failWrites = false;
  bool failReads = false;

  /// What a write throws, when set; a real store throws a storage error.
  Object? writeError;

  @override
  Future<void> write(String namespace, String key, Uint8List bytes) async {
    final Object? error = writeError;
    if (error != null) {
      throw error;
    }
    if (failWrites) {
      throw StateError('write failed');
    }
    data.putIfAbsent(namespace, () => <String, Uint8List>{})[key] = bytes;
  }

  @override
  Future<void> append(String namespace, String key, Uint8List bytes) async {
    final Object? error = writeError;
    if (error != null) {
      throw error;
    }
    if (failWrites) {
      throw StateError('write failed');
    }
    final Map<String, Uint8List> folder = data.putIfAbsent(
      namespace,
      () => <String, Uint8List>{},
    );
    folder[key] = Uint8List.fromList(<int>[...?folder[key], ...bytes]);
  }

  @override
  Future<bool> rename(String namespace, String from, String to) async {
    final Map<String, Uint8List>? folder = data[namespace];
    final Uint8List? bytes = folder?.remove(from);
    if (bytes == null) {
      return false;
    }
    folder![to] = bytes;
    return true;
  }

  @override
  Future<Uint8List?> read(String namespace, String key) async {
    if (failReads) {
      throw StateError('read failed');
    }
    return data[namespace]?[key];
  }

  @override
  Future<bool> delete(String namespace, String key) async =>
      data[namespace]?.remove(key) != null;

  @override
  Future<String?> pathOf(String namespace, String key) async =>
      data[namespace]?.containsKey(key) == true
      ? '/files/$namespace/$key'
      : null;

  @override
  Future<List<FileEntry>> list(String namespace) async => <FileEntry>[
    for (final MapEntry<String, Uint8List> e
        in (data[namespace] ?? <String, Uint8List>{}).entries)
      FileEntry(e.key, e.value.length),
  ];

  @override
  Future<void> clear(String namespace) async => data.remove(namespace);
}

/// A [LocalDatabase] that records what it is asked to run and answers every
/// query with no rows. Real SQL is exercised by the integration tests.
class FakeLocalDatabase implements LocalDatabase {
  final List<String> statements = <String>[];
  DatabaseSchema? schema;
  bool opened = false;

  @override
  bool get isOpen => opened;

  @override
  Future<void> open(DatabaseSchema schema) async {
    this.schema = schema;
    opened = true;
  }

  @override
  Future<void> execute(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async => statements.add(sql);

  @override
  Future<List<DbRow>> query(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async => const <DbRow>[];

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor txn) action) =>
      action(this);

  @override
  Future<void> close() async => opened = false;
}

/// A [LocalDatabase] that understands the few statements the site settings
/// service runs, and keeps its rows in memory. Real SQL is covered by the
/// integration tests on a device.
class FakeSiteDatabase implements LocalDatabase {
  final Map<String, Map<String, Object?>> rows =
      <String, Map<String, Object?>>{};
  bool failReads = false;
  bool failWrites = false;
  bool opened = true;

  @override
  bool get isOpen => opened;

  @override
  Future<void> open(DatabaseSchema schema) async => opened = true;

  @override
  Future<void> execute(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async {
    if (failWrites) {
      throw StateError('write failed');
    }
    if (sql.startsWith('INSERT OR REPLACE INTO site_settings')) {
      final List<String> columns = <String>[
        'host',
        'js_enabled',
        'desktop_mode',
        'adblock_enabled',
        'camera',
        'microphone',
        'location',
        'updated_at',
      ];
      rows[arguments[0]! as String] = <String, Object?>{
        for (int i = 0; i < columns.length; i++) columns[i]: arguments[i],
      };
    } else if (sql.startsWith('DELETE FROM site_settings WHERE host')) {
      rows.remove(arguments[0]);
    } else if (sql == 'DELETE FROM site_settings') {
      rows.clear();
    }
  }

  @override
  Future<List<DbRow>> query(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async {
    if (failReads) {
      throw StateError('read failed');
    }
    return <DbRow>[
      for (final Map<String, Object?> r in rows.values) <String, Object?>{...r},
    ];
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor txn) action) =>
      action(this);

  @override
  Future<void> close() async => opened = false;
}

/// A [Permissions] with settable system answers; records what was asked.
class FakePermissions implements Permissions {
  /// The status per kind; a missing kind is [OsPermissionStatus.denied].
  final Map<SitePermissionKind, OsPermissionStatus> statuses =
      <SitePermissionKind, OsPermissionStatus>{};

  /// What [request] changes a kind to, when it is not granted yet.
  final Map<SitePermissionKind, OsPermissionStatus> onRequest =
      <SitePermissionKind, OsPermissionStatus>{};

  final List<SitePermissionKind> requested = <SitePermissionKind>[];
  int settingsOpened = 0;
  bool notifications = false;
  int notificationRequests = 0;

  @override
  Future<bool> notificationsGranted() async => notifications;

  @override
  Future<bool> requestNotifications() async {
    notificationRequests++;
    return notifications;
  }

  @override
  Future<OsPermissionStatus> status(SitePermissionKind kind) async =>
      statuses[kind] ?? OsPermissionStatus.denied;

  @override
  Future<OsPermissionStatus> request(SitePermissionKind kind) async {
    requested.add(kind);
    final OsPermissionStatus now = await status(kind);
    if (now == OsPermissionStatus.denied) {
      statuses[kind] = onRequest[kind] ?? OsPermissionStatus.denied;
    }
    return statuses[kind]!;
  }

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }
}

/// A [FullscreenController] that records enter and exit.
class FakeFullscreen implements FullscreenController {
  final List<String> calls = <String>[];
  bool _on = false;

  @override
  bool get isFullscreen => _on;

  @override
  Future<void> enter() async {
    _on = true;
    calls.add('enter');
  }

  @override
  Future<void> exit() async {
    _on = false;
    calls.add('exit');
  }
}

/// A [PdfRenderer] that opens nothing.
class FakePdfRenderer implements PdfRenderer {
  /// What [openBytes] returns; invalid when null.
  PdfDocumentSession? session;

  /// When set, [openBytes] needs this password.
  String? passwordRequired;
  final List<String?> passwords = <String?>[];

  @override
  Future<PdfDocumentSession> open(String filePath, {String? password}) async =>
      throw const PdfOpenException(PdfOpenFailure.invalid, 'fake');

  @override
  Future<PdfDocumentSession> openBytes(
    Uint8List bytes, {
    String? password,
  }) async {
    passwords.add(password);
    if (passwordRequired != null && password != passwordRequired) {
      throw const PdfOpenException(PdfOpenFailure.needsPassword, 'fake');
    }
    return session ??
        (throw const PdfOpenException(PdfOpenFailure.invalid, 'fake'));
  }
}

/// An open PDF of blank pages, recording what is drawn.
class FakePdfSession implements PdfDocumentSession {
  FakePdfSession(this.sizes);

  final List<({double width, double height})> sizes;
  final List<int> rendered = <int>[];
  bool disposed = false;

  @override
  int get pageCount => sizes.length;

  @override
  Future<({double width, double height})> pageSize(int index) async =>
      sizes[index];

  @override
  Future<RenderedPdfPage?> renderPage(
    int index, {
    required int pixelWidth,
  }) async {
    rendered.add(index);
    return RenderedPdfPage(
      width: 2,
      height: 2,
      bgra: Uint8List.fromList(List<int>.filled(16, 255)),
    );
  }

  @override
  Future<void> dispose() async => disposed = true;
}

/// Links other apps open, for tests: [initial] is what the app was started
/// with and [send] is a link arriving while it runs.
class FakeIncomingLinks implements IncomingLinks {
  FakeIncomingLinks({this.initial});

  Uri? initial;
  final StreamController<Uri> _controller = StreamController<Uri>.broadcast();

  @override
  Future<Uri?> initialLink() async {
    final Uri? link = initial;
    initial = null;
    return link;
  }

  @override
  Stream<Uri> get links => _controller.stream;

  void send(Uri link) => _controller.add(link);
}

/// A default-browser choice that records the asking.
class FakeDefaultBrowser implements DefaultBrowser {
  FakeDefaultBrowser({
    this.isSupported = true,
    this.outcome = DefaultBrowserOutcome.askedSystem,
  });

  @override
  bool isSupported;
  DefaultBrowserOutcome outcome;
  int requests = 0;

  @override
  Future<DefaultBrowserOutcome> requestDefault() async {
    requests++;
    return outcome;
  }
}

/// A [LocalDatabase] that understands the statements the downloads provider
/// runs, and keeps its rows in memory. Real SQL is covered by the integration
/// tests on a device.
class FakeDownloadsDatabase implements LocalDatabase {
  final Map<String, Map<String, Object?>> rows =
      <String, Map<String, Object?>>{};
  bool failReads = false;
  bool failWrites = false;
  bool opened = true;

  static const List<String> columns = <String>[
    'id',
    'url',
    'file_name',
    'mime_type',
    'total_bytes',
    'received_bytes',
    'status',
    'tier',
    'saved_path',
    'created_at',
    'failure',
    'resumable',
    'referer',
  ];

  @override
  bool get isOpen => opened;

  @override
  Future<void> open(DatabaseSchema schema) async => opened = true;

  @override
  Future<void> execute(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async {
    if (failWrites) {
      throw StateError('write failed');
    }
    if (sql.startsWith('INSERT OR REPLACE INTO downloads')) {
      rows[arguments[0]! as String] = <String, Object?>{
        for (int i = 0; i < columns.length; i++) columns[i]: arguments[i],
      };
    } else if (sql.startsWith('DELETE FROM downloads WHERE id')) {
      rows.remove(arguments[0]);
    } else {
      throw StateError('unexpected statement: $sql');
    }
  }

  @override
  Future<List<DbRow>> query(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) async {
    if (failReads) {
      throw StateError('read failed');
    }
    return <DbRow>[
      for (final Map<String, Object?> r in rows.values) <String, Object?>{...r},
    ];
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor txn) action) =>
      action(this);

  @override
  Future<void> close() async => opened = false;
}

/// A [DownloadEngine] that records what it is asked and lets a test say what
/// happens next.
class FakeDownloadEngine implements DownloadEngine {
  final List<DownloadRequest> started = <DownloadRequest>[];
  final List<String> paused = <String>[];
  final List<String> resumed = <String>[];
  final List<String> canceled = <String>[];
  final List<String> forgotten = <String>[];
  final List<(String, String, String?)> published =
      <(String, String, String?)>[];
  final List<String> deletedFiles = <String>[];

  /// Where [publish] says a file went; null leaves it where it was.
  String? publishTo;
  bool canDeleteFile = true;

  @override
  Future<String?> publish(
    String path, {
    required String fileName,
    String? mimeType,
  }) async {
    published.add((path, fileName, mimeType));
    return publishTo;
  }

  @override
  Future<bool> deleteFile(String path) async {
    deletedFiles.add(path);
    return canDeleteFile;
  }

  bool canPause = true;
  bool canResume = true;
  Object? failStart;

  final StreamController<EngineProgress> _progress =
      StreamController<EngineProgress>.broadcast();
  final StreamController<EngineStatus> _statuses =
      StreamController<EngineStatus>.broadcast();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> start(DownloadRequest request) async {
    final Object? error = failStart;
    if (error != null) {
      throw error;
    }
    started.add(request);
    known.add(request.id);
  }

  @override
  Future<bool> pause(String id) async {
    paused.add(id);
    return canPause;
  }

  @override
  Future<bool> resume(String id) async {
    resumed.add(id);
    return canResume;
  }

  @override
  Future<bool> cancel(String id) async {
    canceled.add(id);
    return true;
  }

  /// The ids the engine knows; a started download is added.
  final Set<String> known = <String>{};

  @override
  Future<bool> knows(String id) async => known.contains(id);

  @override
  Future<void> forget(String id) async => forgotten.add(id);

  @override
  Stream<EngineProgress> get progress => _progress.stream;

  @override
  Stream<EngineStatus> get statuses => _statuses.stream;

  void report(EngineStatus status) => _statuses.add(status);

  void reportProgress(String id, int received, int? total) =>
      _progress.add(EngineProgress(id, received, total));
}

/// A [CookieStore] with a cookie header per host.
class FakeCookieStore implements CookieStore {
  final Map<String, String> byHost = <String, String>{};
  bool fail = false;
  final List<Uri> asked = <Uri>[];

  @override
  Future<String?> cookieHeaderFor(Uri url) async {
    asked.add(url);
    if (fail) {
      throw Exception('cookies unavailable');
    }
    return byHost[url.host];
  }
}
