/// Runs a job somewhere other than the caller's own turn. The job and what it
/// returns must be sendable between isolates when the runner uses another one,
/// and the job must capture nothing it does not need, because everything it
/// captures is copied.
typedef BackgroundRunner = Future<R> Function<R>(R Function() job);

/// Runs the job right here. The default, and what tests use.
Future<R> runHere<R>(R Function() job) async => job();
