import 'package:flutter/foundation.dart';

/// Where a download stands.
enum DownloadStatus { queued, running, paused, completed, failed, canceled }

/// How a download is carried out (see `DownloadService`).
enum DownloadTier {
  /// `background_downloader`: continues with the app in the background, and
  /// can pause and resume when the server allows it.
  background,

  /// A foreground Dart download, with no pause. Only for `http` addresses on
  /// iPhone, where the background transfer service needs `https`.
  foreground,

  /// A blob or data link, read out of the page by script in chunks.
  blob,
}

/// Why a download did not finish. [code] is stable and is the only thing an
/// error report may carry.
enum DownloadFailure {
  /// The blob or data download is larger than the ceiling.
  blobTooLarge('download.blob_too_large'),

  /// POST downloads, streams (HLS, DASH) and unsupported kinds of address.
  notSupported('download.not_supported'),

  /// The foreground download is larger than it may be.
  tooLarge('download.too_large'),

  /// The network failed or timed out.
  network('download.network'),

  /// The server answered with an error status.
  http('download.http'),

  /// The file could not be written, or the phone is full.
  storage('download.storage'),

  /// The app was closed while a download that cannot continue without it was
  /// running.
  interrupted('download.interrupted');

  const DownloadFailure(this.code);

  final String code;

  /// The failure with this [code], or null.
  static DownloadFailure? fromCode(String? code) {
    for (final DownloadFailure failure in values) {
      if (failure.code == code) {
        return failure;
      }
    }
    return null;
  }

  /// Whether trying the same download again could work.
  bool get isRetriable => switch (this) {
    DownloadFailure.network ||
    DownloadFailure.http ||
    DownloadFailure.interrupted ||
    DownloadFailure.storage => true,
    DownloadFailure.blobTooLarge ||
    DownloadFailure.notSupported ||
    DownloadFailure.tooLarge => false,
  };
}

/// A download that could not start or finish, raised by the download service
/// when asking for one.
class DownloadException implements Exception {
  const DownloadException(this.failure, {this.detail});

  final DownloadFailure failure;

  /// Technical detail for the in-memory log. Never shown.
  final String? detail;

  @override
  String toString() => 'DownloadException(${failure.code})';
}

/// What the person is asked before a download starts.
@immutable
class DownloadPrompt {
  const DownloadPrompt({required this.fileName, this.sizeBytes, this.host});

  final String fileName;

  /// Null when the server has not said.
  final int? sizeBytes;

  /// The site it comes from; null for a file the page made itself.
  final String? host;
}

/// Bytes received so far, for a progress bar.
@immutable
class DownloadProgress {
  const DownloadProgress(this.receivedBytes, this.totalBytes);

  final int receivedBytes;

  /// Null while the server has not said how large the file is.
  final int? totalBytes;

  /// 0 to 1, or null when the size is not known.
  double? get fraction {
    final int? total = totalBytes;
    if (total == null || total <= 0) {
      return null;
    }
    return (receivedBytes / total).clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) =>
      other is DownloadProgress &&
      other.receivedBytes == receivedBytes &&
      other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(receivedBytes, totalBytes);
}

const Object _keep = Object();

/// One download, as listed and stored.
@immutable
class DownloadItem {
  const DownloadItem({
    required this.id,
    required this.url,
    required this.fileName,
    required this.tier,
    required this.status,
    required this.createdAt,
    this.mimeType,
    this.totalBytes,
    this.receivedBytes = 0,
    this.savedPath,
    this.failure,
    this.resumable = false,
    this.referer,
  });

  final String id;

  /// The address it came from; for a blob or data link, only its scheme.
  final String url;

  /// The name shown, already made safe and made different from the others.
  final String fileName;
  final String? mimeType;
  final int? totalBytes;
  final int receivedBytes;
  final DownloadStatus status;
  final DownloadTier tier;

  /// Where the finished file is: a path, or a content address on Android.
  final String? savedPath;
  final DateTime createdAt;
  final DownloadFailure? failure;

  /// Whether the server lets this download pause and resume.
  final bool resumable;

  /// The page it was started from, for trying again behind a sign-in.
  final String? referer;

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.running ||
      status == DownloadStatus.paused;

  bool get canPause =>
      tier == DownloadTier.background &&
      status == DownloadStatus.running &&
      resumable;

  bool get canResume =>
      tier == DownloadTier.background && status == DownloadStatus.paused;

  bool get canCancel => isActive;

  /// Whether the file is where other apps can see it (Android's shared
  /// storage), so it outlives its entry in the list.
  bool get isInSharedStorage => savedPath?.startsWith('/storage/') ?? false;

  /// A blob has no address to ask again; anything else can be asked again.
  bool get canRetry =>
      (status == DownloadStatus.failed || status == DownloadStatus.canceled) &&
      tier != DownloadTier.blob &&
      (failure?.isRetriable ?? true);

  DownloadProgress get progress => DownloadProgress(receivedBytes, totalBytes);

  DownloadItem copyWith({
    String? fileName,
    Object? mimeType = _keep,
    Object? totalBytes = _keep,
    int? receivedBytes,
    DownloadStatus? status,
    Object? savedPath = _keep,
    Object? failure = _keep,
    bool? resumable,
  }) => DownloadItem(
    id: id,
    url: url,
    fileName: fileName ?? this.fileName,
    tier: tier,
    status: status ?? this.status,
    createdAt: createdAt,
    mimeType: identical(mimeType, _keep) ? this.mimeType : mimeType as String?,
    totalBytes: identical(totalBytes, _keep)
        ? this.totalBytes
        : totalBytes as int?,
    receivedBytes: receivedBytes ?? this.receivedBytes,
    savedPath: identical(savedPath, _keep)
        ? this.savedPath
        : savedPath as String?,
    failure: identical(failure, _keep)
        ? this.failure
        : failure as DownloadFailure?,
    resumable: resumable ?? this.resumable,
    referer: referer,
  );

  /// The row stored for this download.
  Map<String, Object?> toRow() => <String, Object?>{
    'id': id,
    'url': url,
    'file_name': fileName,
    'mime_type': mimeType,
    'total_bytes': totalBytes,
    'received_bytes': receivedBytes,
    'status': status.name,
    'tier': tier.name,
    'saved_path': savedPath,
    'created_at': createdAt.millisecondsSinceEpoch,
    'failure': failure?.code,
    'resumable': resumable ? 1 : 0,
    'referer': referer,
  };

  /// A download from a stored row, or null when the row is not valid.
  static DownloadItem? fromRow(Map<String, Object?> row) {
    final Object? id = row['id'];
    final Object? url = row['url'];
    final Object? name = row['file_name'];
    final DownloadStatus? status = _byName(
      DownloadStatus.values,
      row['status'],
    );
    final DownloadTier? tier = _byName(DownloadTier.values, row['tier']);
    final Object? created = row['created_at'];
    if (id is! String ||
        id.isEmpty ||
        url is! String ||
        name is! String ||
        name.isEmpty ||
        status == null ||
        tier == null ||
        created is! int) {
      return null;
    }
    final Object? received = row['received_bytes'];
    final Object? total = row['total_bytes'];
    return DownloadItem(
      id: id,
      url: url,
      fileName: name,
      tier: tier,
      status: status,
      createdAt: DateTime.fromMillisecondsSinceEpoch(created),
      mimeType: row['mime_type'] as String?,
      totalBytes: total is int ? total : null,
      receivedBytes: received is int && received >= 0 ? received : 0,
      savedPath: row['saved_path'] as String?,
      failure: DownloadFailure.fromCode(row['failure'] as String?),
      resumable: row['resumable'] == 1,
      referer: row['referer'] as String?,
    );
  }

  static T? _byName<T extends Enum>(List<T> values, Object? name) {
    for (final T value in values) {
      if (value.name == name) {
        return value;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is DownloadItem &&
      other.id == id &&
      other.url == url &&
      other.fileName == fileName &&
      other.mimeType == mimeType &&
      other.totalBytes == totalBytes &&
      other.receivedBytes == receivedBytes &&
      other.status == status &&
      other.tier == tier &&
      other.savedPath == savedPath &&
      other.createdAt == createdAt &&
      other.failure == failure &&
      other.resumable == resumable &&
      other.referer == referer;

  @override
  int get hashCode => Object.hash(
    id,
    url,
    fileName,
    mimeType,
    totalBytes,
    receivedBytes,
    status,
    tier,
    savedPath,
    createdAt,
    failure,
    resumable,
    referer,
  );
}
