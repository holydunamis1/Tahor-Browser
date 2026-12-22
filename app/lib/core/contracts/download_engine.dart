/// What is asked of the engine to download one file.
class DownloadRequest {
  const DownloadRequest({
    required this.id,
    required this.url,
    required this.fileName,
    this.headers = const <String, String>{},
  });

  /// The id the download is listed under; the engine reports under it.
  final String id;
  final Uri url;
  final String fileName;

  /// The web view's cookies, user agent and referer, so a file behind a
  /// sign-in downloads the way it does in the page.
  final Map<String, String> headers;
}

/// How far a download has come.
class EngineProgress {
  const EngineProgress(this.id, this.receivedBytes, this.totalBytes);

  final String id;
  final int receivedBytes;

  /// Null while the server has not said how large the file is.
  final int? totalBytes;
}

/// What the engine says about a state it has reached.
enum EngineState { queued, running, paused, completed, failed, canceled }

/// A change of state, with what is known at that moment.
class EngineStatus {
  const EngineStatus(
    this.id,
    this.state, {
    this.canResume,
    this.totalBytes,
    this.savedPath,
    this.httpStatus,
    this.storageProblem = false,
  });

  final String id;
  final EngineState state;

  /// Whether the server lets it resume, once that is known.
  final bool? canResume;
  final int? totalBytes;

  /// Where the finished file is, for [EngineState.completed].
  final String? savedPath;

  /// The status the server answered with, for [EngineState.failed].
  final int? httpStatus;

  /// For [EngineState.failed]: the file could not be written.
  final bool storageProblem;
}

/// Downloads that carry on with the app in the background (tier 1).
abstract interface class DownloadEngine {
  /// Sets the engine up and lets it report what happened while the app was
  /// closed. Called once, before the first download.
  Future<void> initialize();

  /// Queues [request]. Progress and state come back on the streams.
  Future<void> start(DownloadRequest request);

  /// Pauses a download whose server allows it. False when it cannot be.
  Future<bool> pause(String id);

  /// Resumes a paused download. False when it cannot be.
  Future<bool> resume(String id);

  /// Stops a download and leaves no partial file. False when it is not one
  /// the engine knows.
  Future<bool> cancel(String id);

  /// Whether the engine still has a download with this id, running, paused or
  /// finished. False after its records were lost, which leaves a listed
  /// download with nothing behind it.
  Future<bool> knows(String id);

  /// Removes what the engine keeps about [id] once it is not listed any more.
  Future<void> forget(String id);

  /// Moves a file the app holds to the shared Downloads folder under
  /// [fileName] and returns its new path. Null where that is not possible,
  /// and then the file stays where it was.
  Future<String?> publish(
    String path, {
    required String fileName,
    String? mimeType,
  });

  /// Deletes a saved file. False when it is there and could not be deleted.
  Future<bool> deleteFile(String path);

  Stream<EngineProgress> get progress;

  Stream<EngineStatus> get statuses;
}
