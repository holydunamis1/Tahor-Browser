import 'dart:typed_data';

/// One stored file.
class FileEntry {
  const FileEntry(this.key, this.sizeBytes);

  final String key;
  final int sizeBytes;
}

/// Files by namespace and key (saved web view state, thumbnails, cached
/// blocklists). Keys and namespaces follow `StorageKeys.isValidKey`; anything
/// else throws an `ArgumentError`. Everything else fails with `StorageError`.
abstract interface class FileStore {
  /// Replaces the file atomically: a reader sees the old bytes or the new
  /// bytes, never half of each.
  Future<void> write(String namespace, String key, Uint8List bytes);

  /// The bytes, or null when there is no such file.
  Future<Uint8List?> read(String namespace, String key);

  /// True when a file was removed.
  Future<bool> delete(String namespace, String key);

  /// Adds [bytes] to the end of the file, creating it when it is not there.
  /// For a file that arrives in pieces and is too large to hold in memory.
  Future<void> append(String namespace, String key, Uint8List bytes);

  /// Renames a file within [namespace], replacing [to] when it exists. False
  /// when there is no file called [from].
  Future<bool> rename(String namespace, String from, String to);

  /// Where the file is on disk, or null when there is no such file. For
  /// handing a saved file to another app.
  Future<String?> pathOf(String namespace, String key);

  Future<List<FileEntry>> list(String namespace);

  /// Removes every file of [namespace].
  Future<void> clear(String namespace);
}
