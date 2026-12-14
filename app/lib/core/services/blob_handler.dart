import 'dart:convert';
import 'dart:typed_data';

import '../constants/app_constants.dart';
import '../contracts/file_store.dart';
import '../models/download_item.dart';
import '../utils/file_name_utils.dart';

/// What a page said about a blob it is about to send.
class BlobStart {
  const BlobStart({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String id;

  /// The name the page gave, not yet made safe.
  final String name;

  /// A plausible type, or null.
  final String? mimeType;
  final int sizeBytes;
}

/// How receiving a blob ended.
class BlobResult {
  const BlobResult.saved(this.id, {required this.sizeBytes, required this.key})
    : failure = null;

  const BlobResult.failed(this.id, this.failure, {this.sizeBytes}) : key = null;

  final String id;

  /// Null when it was saved.
  final DownloadFailure? failure;

  /// The size, in bytes, of what was saved or of what was refused.
  final int? sizeBytes;

  /// Where it was saved in the app's storage, when it was.
  final String? key;

  bool get isSaved => failure == null;
}

/// Takes the pieces of a blob from the page script (see `blobCaptureScript`),
/// puts them together, and writes the file.
///
/// The page is not trusted: ids, sizes, types and pieces are checked, only a
/// few blobs are received at once, and nothing over the ceiling is kept.
class BlobHandler {
  BlobHandler({
    required FileStore files,
    required this.onStart,
    required this.onResult,
    this.ceilingBytes = AppConstants.blobCeilingBytes,
    this.namespace = 'downloads',
    this.maxSessions = 4,
  }) : _files = files;

  final FileStore _files;

  /// Called when a blob is announced, before any of it is received. It says
  /// what key the file is to be saved under, or null to refuse the blob.
  final String? Function(BlobStart start) onStart;

  /// Called once for each blob, when it is saved or refused.
  final void Function(BlobResult result) onResult;

  final int ceilingBytes;
  final String namespace;

  /// Blobs received at the same time; the oldest is dropped past this.
  final int maxSessions;

  final Map<String, _Session> _sessions = <String, _Session>{};

  static final RegExp _validId = RegExp(r'^[A-Za-z0-9_-]{6,40}$');

  /// Stops receiving the blob [id]; the script is told to stop at its next
  /// piece. Nothing is reported for it.
  void cancel(String id) => _sessions.remove(id);

  /// Handles one message from the script and returns what the script is told:
  /// `ok` to carry on, `abort` to stop sending.
  Future<String> handle(Object? message) async {
    if (message is! Map) {
      return 'abort';
    }
    final Object? type = message['type'];
    final Object? id = message['id'];
    if (id is! String || !_validId.hasMatch(id)) {
      return 'abort';
    }
    switch (type) {
      case 'start':
        return _start(id, message);
      case 'chunk':
        return _chunk(id, message);
      case 'end':
        return _end(id);
      case 'error':
        return _error(id);
    }
    return 'abort';
  }

  String _start(String id, Map<Object?, Object?> message) {
    if (_sessions.containsKey(id)) {
      return 'abort';
    }
    final Object? size = message['size'];
    if (size is! int || size < 0) {
      return 'abort';
    }
    final Object? name = message['name'];
    final Object? mime = message['mime'];
    final BlobStart start = BlobStart(
      id: id,
      name: name is String ? name : '',
      mimeType: mime is String ? normalizeMimeType(mime) : null,
      sizeBytes: size,
    );
    while (_sessions.length >= maxSessions) {
      final String oldest = _sessions.keys.first;
      _sessions.remove(oldest);
      onResult(BlobResult.failed(oldest, DownloadFailure.interrupted));
    }
    final String? key = onStart(start);
    if (key == null) {
      return 'abort';
    }
    if (size > ceilingBytes) {
      onResult(
        BlobResult.failed(id, DownloadFailure.blobTooLarge, sizeBytes: size),
      );
      return 'abort';
    }
    _sessions[id] = _Session(key, size);
    return 'ok';
  }

  String _chunk(String id, Map<Object?, Object?> message) {
    final _Session? session = _sessions[id];
    if (session == null) {
      return 'abort';
    }
    final Object? index = message['index'];
    final Object? data = message['data'];
    if (index != session.nextIndex || data is! String) {
      return _drop(id, DownloadFailure.interrupted);
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } on FormatException {
      return _drop(id, DownloadFailure.interrupted);
    }
    session.received += bytes.length;
    if (session.received > session.declaredSize ||
        session.received > ceilingBytes) {
      return _drop(id, DownloadFailure.blobTooLarge, size: session.received);
    }
    session.builder.add(bytes);
    session.nextIndex += 1;
    return 'ok';
  }

  Future<String> _end(String id) async {
    final _Session? session = _sessions.remove(id);
    if (session == null) {
      return 'abort';
    }
    if (session.received != session.declaredSize) {
      onResult(BlobResult.failed(id, DownloadFailure.interrupted));
      return 'abort';
    }
    try {
      await _files.write(namespace, session.key, session.builder.takeBytes());
    } on Exception {
      onResult(BlobResult.failed(id, DownloadFailure.storage));
      return 'abort';
    }
    onResult(
      BlobResult.saved(id, sizeBytes: session.received, key: session.key),
    );
    return 'ok';
  }

  String _error(String id) {
    final bool known = _sessions.containsKey(id);
    _sessions.remove(id);
    if (known) {
      onResult(BlobResult.failed(id, DownloadFailure.interrupted));
    }
    return 'abort';
  }

  String _drop(String id, DownloadFailure failure, {int? size}) {
    _sessions.remove(id);
    onResult(BlobResult.failed(id, failure, sizeBytes: size));
    return 'abort';
  }
}

class _Session {
  _Session(this.key, this.declaredSize);

  final String key;
  final int declaredSize;
  final BytesBuilder builder = BytesBuilder(copy: false);
  int nextIndex = 0;
  int received = 0;
}
