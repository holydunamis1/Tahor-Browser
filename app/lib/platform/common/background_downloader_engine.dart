import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';

import '../../core/contracts/download_engine.dart';

/// The words of the download notification, until the app is localized.
class DownloadNotificationText {
  const DownloadNotificationText({
    this.running = 'Downloading',
    this.complete = 'Download complete',
    this.error = 'Download failed',
    this.paused = 'Download paused',
    this.body = '{filename}',
  });

  final String running;
  final String complete;
  final String error;
  final String paused;

  /// `{filename}` is replaced with the file's name.
  final String body;
}

/// [DownloadEngine] over `background_downloader`: downloads that carry on with
/// the app in the background, show a notification with Pause and Cancel, and
/// are picked up again after the app was closed.
///
/// A download is saved in the app's own folder first. On Android a finished
/// file is then moved to the shared Downloads folder (through the media
/// store, which needs no permission from Android 10 on); on iPhone it stays
/// in the app's Documents, from where it is opened or shared.
class BackgroundDownloaderEngine implements DownloadEngine {
  BackgroundDownloaderEngine({
    required this.isAndroid,
    FileDownloader? downloader,
    this.text = const DownloadNotificationText(),
  }) : _downloader = downloader ?? FileDownloader();

  final bool isAndroid;
  final FileDownloader _downloader;
  final DownloadNotificationText text;

  final StreamController<EngineProgress> _progress =
      StreamController<EngineProgress>.broadcast();
  final StreamController<EngineStatus> _statuses =
      StreamController<EngineStatus>.broadcast();
  final Map<String, int> _expected = <String, int>{};
  StreamSubscription<TaskUpdate>? _updates;

  /// The folder, under the app's storage, the files are first saved in.
  static const String folder = 'downloads';

  BaseDirectory get _base => isAndroid
      ? BaseDirectory.applicationSupport
      : BaseDirectory.applicationDocuments;

  /// Sets up notifications, starts listening, and lets the plugin report what
  /// happened while the app was closed. Call once, before downloads start.
  @override
  Future<void> initialize() async {
    // Once is enough: a second call (a test launching the app again) would
    // listen twice and report everything twice.
    if (_updates != null) {
      return;
    }
    _downloader.configureNotification(
      running: TaskNotification(text.running, text.body),
      complete: TaskNotification(text.complete, text.body),
      error: TaskNotification(text.error, text.body),
      paused: TaskNotification(text.paused, text.body),
      progressBar: true,
      tapOpensFile: true,
    );
    _updates = _downloader.updates.listen(_onUpdate);
    await _downloader.start(autoCleanDatabase: true);
  }

  @override
  Future<void> start(DownloadRequest request) async {
    final DownloadTask task = DownloadTask(
      taskId: request.id,
      url: request.url.toString(),
      filename: request.fileName,
      headers: request.headers,
      directory: folder,
      baseDirectory: _base,
      updates: Updates.statusAndProgress,
      // With pause allowed, a download that reaches Android's nine minute
      // limit pauses itself and carries on, instead of failing.
      allowPause: true,
      retries: 2,
      displayName: request.fileName,
    );
    if (!await _downloader.enqueue(task)) {
      throw StateError('the download could not be queued');
    }
  }

  @override
  Future<bool> pause(String id) async {
    final Task? task = await _downloader.taskForId(id);
    return task is DownloadTask && await _downloader.pause(task);
  }

  @override
  Future<bool> resume(String id) async {
    final Task? task = await _downloader.taskForId(id);
    return task is DownloadTask && await _downloader.resume(task);
  }

  @override
  Future<bool> cancel(String id) => _downloader.cancelTaskWithId(id);

  @override
  Future<bool> knows(String id) async {
    if (await _downloader.taskForId(id) != null) {
      return true;
    }
    return await _downloader.database.recordForId(id) != null;
  }

  @override
  Future<void> forget(String id) async {
    _expected.remove(id);
    final TaskRecord? record = await _downloader.database.recordForId(id);
    if (record != null && !isAndroid) {
      // On iPhone the file is still in the app's folder; on Android it was
      // moved to the shared Downloads folder, which is the person's.
      try {
        final File file = File(await record.task.filePath());
        if (await file.exists()) {
          await file.delete();
        }
      } on Exception {
        // Not there, or not deletable; the record is removed anyway.
      }
    }
    await _downloader.database.deleteRecordWithId(id);
  }

  @override
  Stream<EngineProgress> get progress => _progress.stream;

  @override
  Stream<EngineStatus> get statuses => _statuses.stream;

  void _onUpdate(TaskUpdate update) {
    switch (update) {
      case TaskStatusUpdate():
        unawaited(_onStatus(update));
      case TaskProgressUpdate():
        if (update.progress < 0) {
          return;
        }
        final int total = update.expectedFileSize;
        if (total > 0) {
          _expected[update.task.taskId] = total;
        }
        _progress.add(
          EngineProgress(
            update.task.taskId,
            total > 0 ? (update.progress * total).round() : 0,
            total > 0 ? total : null,
          ),
        );
    }
  }

  Future<void> _onStatus(TaskStatusUpdate update) async {
    final Task task = update.task;
    final String id = task.taskId;
    switch (update.status) {
      case TaskStatus.enqueued:
      case TaskStatus.waitingToRetry:
        _statuses.add(EngineStatus(id, EngineState.queued));
      case TaskStatus.running:
        bool? canResume;
        if (task is DownloadTask) {
          canResume = await _downloader.taskCanResume(task);
        }
        _statuses.add(
          EngineStatus(
            id,
            EngineState.running,
            canResume: canResume,
            totalBytes: _expected[id],
          ),
        );
      case TaskStatus.paused:
        _statuses.add(EngineStatus(id, EngineState.paused));
      case TaskStatus.complete:
        await _complete(task);
      case TaskStatus.notFound:
        _statuses.add(EngineStatus(id, EngineState.failed, httpStatus: 404));
      case TaskStatus.failed:
        final TaskException? error = update.exception;
        _statuses.add(
          EngineStatus(
            id,
            EngineState.failed,
            httpStatus: error is TaskHttpException
                ? (error.httpResponseCode > 0 ? error.httpResponseCode : null)
                : null,
            storageProblem: error is TaskFileSystemException,
          ),
        );
      case TaskStatus.canceled:
        _statuses.add(EngineStatus(id, EngineState.canceled));
    }
  }

  Future<void> _complete(Task task) async {
    final String id = task.taskId;
    String? path;
    try {
      if (isAndroid && task is DownloadTask) {
        path = await _moveToDownloads(task);
      }
      path ??= await task.filePath();
    } on Exception {
      path = null;
    }
    int? size = _expected[id];
    if (size == null && path != null) {
      // The server did not say how large it was; the file does.
      try {
        size = await File(path).length();
      } on FileSystemException {
        // The size stays unknown.
      }
    }
    _statuses.add(
      EngineStatus(
        id,
        EngineState.completed,
        totalBytes: size,
        savedPath: path,
      ),
    );
  }

  /// Moves a finished file to the shared Downloads folder. Before Android 10
  /// that needs the storage permission, which is asked for here; if it is not
  /// given the file stays in the app's folder, where it can still be opened.
  Future<String?> _moveToDownloads(DownloadTask task) async {
    if (!await _mayUseSharedStorage()) {
      return null;
    }
    return _downloader.moveToSharedStorage(task, SharedStorage.downloads);
  }

  Future<bool> _mayUseSharedStorage() async {
    final String version = await _downloader.platformVersion();
    final int? api = int.tryParse(version);
    if (api != null && api < 29) {
      final PermissionType type = PermissionType.androidSharedStorage;
      if (await _downloader.permissions.status(type) !=
              PermissionStatus.granted &&
          await _downloader.permissions.request(type) !=
              PermissionStatus.granted) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<String?> publish(
    String path, {
    required String fileName,
    String? mimeType,
  }) async {
    if (!isAndroid) {
      return null;
    }
    try {
      final File source = File(path);
      // The file is stored under a key of its own; it is moved out under the
      // name the person saw.
      final Directory staging = await Directory('${source.parent.path}/publish')
          .create(recursive: true);
      final File staged = await source.rename('${staging.path}/$fileName');
      String? moved;
      try {
        if (await _mayUseSharedStorage()) {
          moved = await _downloader.moveFileToSharedStorage(
            staged.path,
            SharedStorage.downloads,
            mimeType: mimeType,
          );
        }
      } finally {
        if (moved == null && await staged.exists()) {
          await staged.rename(path);
        }
      }
      return moved;
    } on Exception {
      return null;
    }
  }

  @override
  Future<bool> deleteFile(String path) async {
    try {
      final File file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> dispose() async {
    await _updates?.cancel();
    await _progress.close();
    await _statuses.close();
  }
}
