import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/download_item.dart';

void main() {
  final DateTime created = DateTime.fromMillisecondsSinceEpoch(1765704600000);

  DownloadItem base({
    DownloadStatus status = DownloadStatus.running,
    DownloadTier tier = DownloadTier.background,
    bool resumable = true,
    DownloadFailure? failure,
  }) => DownloadItem(
    id: 'd1',
    url: 'https://e.com/a.zip',
    fileName: 'a.zip',
    tier: tier,
    status: status,
    createdAt: created,
    resumable: resumable,
    failure: failure,
    totalBytes: 100,
    receivedBytes: 25,
  );

  test('a row round-trips', () {
    final DownloadItem item = base().copyWith(
      mimeType: 'application/zip',
      savedPath: '/x/a.zip',
      failure: DownloadFailure.http,
    );
    final DownloadItem? back = DownloadItem.fromRow(item.toRow());
    expect(back, item);
  });

  test('copyWith can set a value to null and can leave it alone', () {
    final DownloadItem failed = base(
      status: DownloadStatus.failed,
      failure: DownloadFailure.network,
    );
    expect(failed.copyWith(failure: null).failure, isNull);
    expect(
      failed.copyWith(status: DownloadStatus.running).failure,
      DownloadFailure.network,
    );
    expect(failed.copyWith(totalBytes: null).totalBytes, isNull);
    expect(failed.copyWith().totalBytes, 100);
  });

  test('a row without what is needed is not a download', () {
    final Map<String, Object?> good = base().toRow();
    for (final String key in <String>[
      'id',
      'url',
      'file_name',
      'status',
      'tier',
      'created_at',
    ]) {
      expect(
        DownloadItem.fromRow(<String, Object?>{...good, key: null}),
        isNull,
        reason: key,
      );
    }
    expect(
      DownloadItem.fromRow(<String, Object?>{...good, 'status': 'zz'}),
      isNull,
    );
    expect(DownloadItem.fromRow(<String, Object?>{...good, 'id': ''}), isNull);
  });

  test('a stored failure code the app does not know is no failure', () {
    final DownloadItem? item = DownloadItem.fromRow(<String, Object?>{
      ...base(status: DownloadStatus.failed).toRow(),
      'failure': 'download.from_the_future',
    });
    expect(item!.failure, isNull);
  });

  test('what can be done follows the state', () {
    expect(base().canPause, isTrue);
    expect(base(resumable: false).canPause, isFalse);
    expect(base(tier: DownloadTier.foreground).canPause, isFalse);
    expect(base(status: DownloadStatus.paused).canResume, isTrue);
    expect(base(status: DownloadStatus.running).canResume, isFalse);
    expect(base().canCancel, isTrue);
    expect(base(status: DownloadStatus.completed).canCancel, isFalse);
  });

  test(
    'retry is for a failed or canceled download that can be asked again',
    () {
      expect(base(status: DownloadStatus.failed).canRetry, isTrue);
      expect(base(status: DownloadStatus.canceled).canRetry, isTrue);
      expect(base(status: DownloadStatus.running).canRetry, isFalse);
      expect(
        base(status: DownloadStatus.failed, tier: DownloadTier.blob).canRetry,
        isFalse,
      );
      expect(
        base(
          status: DownloadStatus.failed,
          failure: DownloadFailure.notSupported,
        ).canRetry,
        isFalse,
      );
      expect(
        base(
          status: DownloadStatus.failed,
          failure: DownloadFailure.network,
        ).canRetry,
        isTrue,
      );
    },
  );

  test('every failure has its own stable code', () {
    final Set<String> codes = <String>{
      for (final DownloadFailure f in DownloadFailure.values) f.code,
    };
    expect(codes, hasLength(DownloadFailure.values.length));
    for (final DownloadFailure f in DownloadFailure.values) {
      expect(f.code, startsWith('download.'));
      expect(DownloadFailure.fromCode(f.code), f);
    }
    expect(DownloadFailure.fromCode(null), isNull);
  });

  test('progress as a fraction', () {
    expect(const DownloadProgress(50, 200).fraction, 0.25);
    expect(const DownloadProgress(50, null).fraction, isNull);
    expect(const DownloadProgress(50, 0).fraction, isNull);
    expect(const DownloadProgress(300, 200).fraction, 1.0);
  });
}
