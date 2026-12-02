import 'dart:isolate';

/// Runs the job on another isolate, so parsing and compiling a blocklist never
/// hold up the first frame or scrolling. The job and its result must be
/// sendable, and the job copies everything it captures. The only file that
/// starts isolates.
Future<R> runInIsolate<R>(R Function() job) => Isolate.run<R>(job);
