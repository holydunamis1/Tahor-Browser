import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/download_engine.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/providers/downloads_provider.dart';
import 'package:tahorbrowser/core/services/download_service.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';

import 'support/blocklist_support.dart';
import 'support/fakes.dart';

void main() {
  late FakeDownloadEngine engine;
  late FakeCookieStore cookies;
  late FakeHttpClient http;
  late FakeFileStore files;
  late FakeDownloadsDatabase db;
  late DownloadsProvider downloads;
  late DownloadService service;
  late List<(Uri, String?)> blobRequests;
  late List<(Uri, String?)> resendRequests;
  late int resendFailures;
  late DateTime now;
  bool? confirmAnswer;
  late int ids;

  DownloadService make({bool isIos = false, bool withBlobRequest = true}) =>
      DownloadService(
        engine: engine,
        cookies: cookies,
        http: http,
        files: files,
        downloads: downloads,
        isIos: isIos,
        userAgent: () => 'TestAgent/1.0',
        requestBlob: withBlobRequest
            ? (Uri url, String? name) async => blobRequests.add((url, name))
            : null,
        confirmResend: confirmAnswer == null
            ? null
            : (DownloadSource s) async => confirmAnswer!,
        requestResend: confirmAnswer == null
            ? null
            : (Uri url, String? name) async => resendRequests.add((url, name)),
        onResendFailed: () => resendFailures++,
        clock: () => now.add(Duration(seconds: ids)),
        idGenerator: () => 'd${ids++}',
      );

  setUp(() {
    engine = FakeDownloadEngine();
    cookies = FakeCookieStore();
    http = FakeHttpClient();
    files = FakeFileStore();
    db = FakeDownloadsDatabase();
    downloads = DownloadsProvider(db, PersistenceGuard());
    blobRequests = <(Uri, String?)>[];
    resendRequests = <(Uri, String?)>[];
    resendFailures = 0;
    now = DateTime.utc(2026, 12, 14, 12);
    confirmAnswer = true;
    ids = 0;
    service = make()..start();
  });

  tearDown(() {
    service.dispose();
    downloads.dispose();
  });

  DownloadSource source(
    String url, {
    String? name,
    String? mime,
    int? length,
    String method = 'GET',
    String? userAgent,
    String? referer,
  }) => DownloadSource(
    url: Uri.parse(url),
    fileName: name,
    mimeType: mime,
    contentLength: length,
    method: method,
    userAgent: userAgent,
    referer: referer == null ? null : Uri.parse(referer),
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  DownloadItem item(String id) => downloads.byId(id)!;

  group('which path an address takes', () {
    DownloadTier tier(
      String url, {
      bool isIos = false,
      String method = 'GET',
    }) => DownloadService.tierFor(Uri.parse(url), isIos: isIos, method: method);

    test('https is background on both platforms', () {
      expect(tier('https://e.com/a.zip'), DownloadTier.background);
      expect(tier('https://e.com/a.zip', isIos: true), DownloadTier.background);
    });

    test('http is foreground on iPhone only', () {
      expect(tier('http://e.com/a.zip', isIos: true), DownloadTier.foreground);
      expect(tier('http://e.com/a.zip'), DownloadTier.background);
    });

    test('blob and data addresses are read from the page', () {
      expect(tier('blob:https://e.com/1234'), DownloadTier.blob);
      expect(tier('data:text/plain;base64,aGk='), DownloadTier.blob);
    });

    DownloadException refused(void Function() action) {
      try {
        action();
      } on DownloadException catch (e) {
        return e;
      }
      fail('nothing was refused');
    }

    test('a POST, a stream and other addresses are not supported', () {
      expect(
        refused(() => tier('https://e.com/a', method: 'POST')).failure,
        DownloadFailure.notSupported,
      );
      expect(
        refused(() => tier('https://e.com/v/index.m3u8')).failure,
        DownloadFailure.notSupported,
      );
      expect(
        refused(() => tier('https://e.com/v/a.mpd')).failure,
        DownloadFailure.notSupported,
      );
      for (final String url in <String>[
        'ftp://e.com/a',
        'file:///data/a',
        'content://media/1',
        'javascript:alert(1)',
        'https:///a',
      ]) {
        expect(refused(() => tier(url)).failure, DownloadFailure.notSupported);
      }
    });

    test('the manifest check also looks at the type', () {
      expect(
        () => DownloadService.tierFor(
          Uri.parse('https://e.com/play'),
          isIos: false,
          mimeType: 'application/vnd.apple.mpegurl',
        ),
        throwsA(isA<DownloadException>()),
      );
    });
  });

  group('starting a download in the background', () {
    test(
      'sends the cookies, user agent and referer with the request',
      () async {
        cookies.byHost['files.example.com'] = 'session=abc; theme=dark';
        final DownloadItem started = (await service.download(
          source(
            'https://files.example.com/private/report.pdf',
            referer: 'https://files.example.com/account',
          ),
        ))!;
        final DownloadRequest request = engine.started.single;
        expect(request.id, started.id);
        expect(
          request.url,
          Uri.parse('https://files.example.com/private/report.pdf'),
        );
        expect(request.fileName, 'report.pdf');
        expect(request.headers, <String, String>{
          'Cookie': 'session=abc; theme=dark',
          'User-Agent': 'TestAgent/1.0',
          'Referer': 'https://files.example.com/account',
        });
        expect(cookies.asked.single.host, 'files.example.com');
      },
    );

    test('the web view\'s own user agent wins over the default', () async {
      await service.download(
        source('https://e.com/a.zip', userAgent: 'WebView/9'),
      );
      expect(engine.started.single.headers['User-Agent'], 'WebView/9');
    });

    test(
      'no cookies, and a referer that is not a web page, send nothing',
      () async {
        await service.download(
          source('https://e.com/a.zip', referer: 'android-app://com.x'),
        );
        expect(engine.started.single.headers.keys, <String>['User-Agent']);
      },
    );

    test(
      'an unreadable cookie store means no cookies, not no download',
      () async {
        cookies.fail = true;
        await service.download(source('https://e.com/a.zip'));
        expect(engine.started, hasLength(1));
        expect(engine.started.single.headers.containsKey('Cookie'), isFalse);
      },
    );

    test('lists it as queued with a safe, unique name', () async {
      final DownloadItem a = (await service.download(
        source('https://e.com/x', name: '../../a.pdf', mime: 'application/pdf'),
      ))!;
      final DownloadItem b = (await service.download(
        source('https://e.com/y', name: 'a.pdf', length: 5000),
      ))!;
      expect(a.fileName, 'a.pdf');
      expect(b.fileName, 'a (1).pdf');
      expect(a.status, DownloadStatus.queued);
      expect(a.tier, DownloadTier.background);
      expect(a.mimeType, 'application/pdf');
      expect(b.totalBytes, 5000);
      expect(downloads.value.map((DownloadItem i) => i.id), <String>[
        b.id,
        a.id,
      ]);
      expect(db.rows.keys, containsAll(<String>[a.id, b.id]));
    });

    test('a download that cannot be queued is listed as failed', () async {
      engine.failStart = Exception('no worker');
      final DownloadItem started = (await service.download(
        source('https://e.com/a.zip'),
      ))!;
      expect(item(started.id).status, DownloadStatus.failed);
      expect(item(started.id).failure, DownloadFailure.network);
    });

    test('a stream or a POST starts nothing', () async {
      await expectLater(
        service.download(source('https://e.com/a.m3u8')),
        throwsA(
          isA<DownloadException>().having(
            (DownloadException e) => e.failure,
            'failure',
            DownloadFailure.notSupported,
          ),
        ),
      );
      await expectLater(
        service.download(source('https://e.com/a', method: 'POST')),
        throwsA(isA<DownloadException>()),
      );
      expect(engine.started, isEmpty);
      expect(downloads.value, isEmpty);
    });
  });

  group('what the engine reports', () {
    late String id;

    setUp(() async {
      id = (await service.download(source('https://e.com/a.zip')))!.id;
    });

    test('running, with whether the server can resume', () async {
      engine.report(
        EngineStatus(id, EngineState.running, canResume: true, totalBytes: 900),
      );
      await settle();
      expect(item(id).status, DownloadStatus.running);
      expect(item(id).resumable, isTrue);
      expect(item(id).totalBytes, 900);
      expect(item(id).canPause, isTrue);
    });

    test('progress moves the notifier and not the list', () async {
      int listChanges = 0;
      downloads.addListener(() => listChanges++);
      final List<DownloadProgress> seen = <DownloadProgress>[];
      downloads
          .progressOf(id)
          .addListener(() => seen.add(downloads.progressOf(id).value));
      engine.reportProgress(id, 100, 1000);
      engine.reportProgress(id, 400, 1000);
      await settle();
      expect(seen.map((DownloadProgress p) => p.receivedBytes), <int>[
        100,
        400,
      ]);
      expect(seen.last.fraction, 0.4);
      expect(listChanges, 0);
    });

    test('paused keeps how far it had come', () async {
      engine.reportProgress(id, 300, 1000);
      engine.report(EngineStatus(id, EngineState.running, canResume: true));
      await settle();
      engine.report(EngineStatus(id, EngineState.paused));
      await settle();
      expect(item(id).status, DownloadStatus.paused);
      expect(item(id).receivedBytes, 300);
      expect(item(id).canResume, isTrue);
    });

    test('completed records where the file is', () async {
      engine.reportProgress(id, 900, 900);
      engine.report(
        EngineStatus(
          id,
          EngineState.completed,
          totalBytes: 900,
          savedPath: '/storage/emulated/0/Download/a.zip',
        ),
      );
      await settle();
      expect(item(id).status, DownloadStatus.completed);
      expect(item(id).savedPath, '/storage/emulated/0/Download/a.zip');
      expect(item(id).receivedBytes, 900);
      expect(item(id).isActive, isFalse);
    });

    test('failures are told apart', () async {
      engine.report(EngineStatus(id, EngineState.failed, httpStatus: 404));
      await settle();
      expect(item(id).failure, DownloadFailure.http);

      final String second = (await service.download(
        source('https://e.com/b.zip'),
      ))!.id;
      engine.report(
        EngineStatus(second, EngineState.failed, storageProblem: true),
      );
      await settle();
      expect(item(second).failure, DownloadFailure.storage);

      final String third = (await service.download(
        source('https://e.com/c.zip'),
      ))!.id;
      engine.report(EngineStatus(third, EngineState.failed));
      await settle();
      expect(item(third).failure, DownloadFailure.network);
    });

    test('a late report about something that ended changes nothing', () async {
      engine.report(EngineStatus(id, EngineState.canceled));
      await settle();
      engine.report(EngineStatus(id, EngineState.running));
      await settle();
      expect(item(id).status, DownloadStatus.canceled);
    });

    test('a report about a download that is not listed is ignored', () async {
      engine.report(const EngineStatus('nope', EngineState.running));
      await settle();
      expect(downloads.byId('nope'), isNull);
    });
  });

  group('pause, resume, cancel', () {
    late String id;

    setUp(() async {
      id = (await service.download(source('https://e.com/a.zip')))!.id;
      engine.report(EngineStatus(id, EngineState.running, canResume: true));
      await settle();
    });

    test('pause and resume go to the engine', () async {
      await service.pause(id);
      expect(engine.paused, <String>[id]);
      engine.report(EngineStatus(id, EngineState.paused));
      await settle();
      await service.resume(id);
      expect(engine.resumed, <String>[id]);
    });

    test('a server that cannot resume is not offered pause again', () async {
      engine.canPause = false;
      await service.pause(id);
      expect(item(id).canPause, isFalse);
      expect(item(id).resumable, isFalse);
    });

    test('pause does nothing when the server cannot resume', () async {
      engine.report(EngineStatus(id, EngineState.running, canResume: false));
      await settle();
      await service.pause(id);
      expect(engine.paused, isEmpty);
    });

    test('a resume the engine refuses fails the download', () async {
      engine.report(EngineStatus(id, EngineState.paused));
      await settle();
      engine.canResume = false;
      await service.resume(id);
      expect(item(id).status, DownloadStatus.failed);
    });

    test('cancel stops it and lists it as canceled', () async {
      await service.cancel(id);
      expect(engine.canceled, <String>[id]);
      expect(item(id).status, DownloadStatus.canceled);
      await service.cancel(id);
      expect(engine.canceled, hasLength(1), reason: 'nothing left to cancel');
    });

    test('a finished download is not paused or canceled', () async {
      engine.report(EngineStatus(id, EngineState.completed));
      await settle();
      await service.pause(id);
      await service.cancel(id);
      expect(engine.paused, isEmpty);
      expect(engine.canceled, isEmpty);
    });
  });

  group('retry and delete', () {
    test(
      'retrying starts the same address again in place of the old entry',
      () async {
        cookies.byHost['e.com'] = 'fresh=1';
        final String id = (await service.download(
          source('https://e.com/a.zip', referer: 'https://e.com/page'),
        ))!.id;
        engine.report(EngineStatus(id, EngineState.failed, httpStatus: 503));
        await settle();
        final DownloadItem? again = await service.retry(id);
        expect(again, isNotNull);
        expect(again!.id, isNot(id));
        expect(
          again.fileName,
          'a.zip',
          reason: 'the old entry gave its name back',
        );
        expect(downloads.byId(id), isNull);
        expect(engine.forgotten, contains(id));
        expect(engine.started.last.headers['Referer'], 'https://e.com/page');
        expect(engine.started.last.headers['Cookie'], 'fresh=1');
      },
    );

    test(
      'only a failed or canceled download that can be asked again retries',
      () async {
        final String id = (await service.download(
          source('https://e.com/a.zip'),
        ))!.id;
        expect(await service.retry(id), isNull, reason: 'still queued');
        expect(await service.retry('nope'), isNull);
        engine.report(EngineStatus(id, EngineState.canceled));
        await settle();
        expect(await service.retry(id), isNotNull);
      },
    );

    test('delete removes the entry and what the engine keeps', () async {
      final String id = (await service.download(source('https://e.com/a.zip')))!
          .id;
      engine.report(EngineStatus(id, EngineState.completed));
      await settle();
      await service.delete(id);
      expect(downloads.byId(id), isNull);
      expect(db.rows, isEmpty);
      expect(engine.forgotten, <String>[id]);
    });

    test('deleting a running download stops it first', () async {
      final String id = (await service.download(source('https://e.com/a.zip')))!
          .id;
      engine.report(EngineStatus(id, EngineState.running));
      await settle();
      await service.delete(id);
      expect(engine.canceled, <String>[id]);
      expect(downloads.byId(id), isNull);
    });
  });

  group('the foreground path', () {
    setUp(() {
      service.dispose();
      service = make(isIos: true)..start();
    });

    test(
      'http on iPhone is downloaded in Dart with the same headers',
      () async {
        cookies.byHost['e.com'] = 'a=b';
        http.answer('http://e.com/doc.pdf', utf8.encode('PDFDATA'));
        http.progress.add((3, 7));
        final DownloadItem started = (await service.download(
          source('http://e.com/doc.pdf', referer: 'http://e.com/'),
        ))!;
        expect(started.tier, DownloadTier.foreground);
        await settle();
        await settle();
        expect(engine.started, isEmpty);
        expect(http.requestHeaders.single, <String, String>{
          'Cookie': 'a=b',
          'User-Agent': 'TestAgent/1.0',
          'Referer': 'http://e.com/',
        });
        final DownloadItem done = item(started.id);
        expect(done.status, DownloadStatus.completed);
        expect(done.receivedBytes, 7);
        expect(done.savedPath, '/files/downloads/${started.id}-doc.pdf');
        expect(
          files.data['downloads']!['${started.id}-doc.pdf'],
          utf8.encode('PDFDATA'),
        );
      },
    );

    test('a server error fails it', () async {
      http.answer('http://e.com/a.zip', <int>[], status: 500);
      final String id = (await service.download(source('http://e.com/a.zip')))!
          .id;
      await settle();
      await settle();
      expect(item(id).failure, DownloadFailure.http);
    });

    test('a network error fails it', () async {
      http.failWith = const NetworkError.offline();
      final String id = (await service.download(source('http://e.com/a.zip')))!
          .id;
      await settle();
      await settle();
      expect(item(id).status, DownloadStatus.failed);
      expect(item(id).failure, DownloadFailure.network);
    });

    test('a full phone fails it as a storage problem', () async {
      http.answer('http://e.com/a.zip', <int>[1, 2]);
      files.writeError = const StorageError.writeFailed(detail: 'full');
      final String id = (await service.download(source('http://e.com/a.zip')))!
          .id;
      await settle();
      await settle();
      expect(item(id).status, DownloadStatus.failed);
      expect(item(id).failure, DownloadFailure.storage);
    });

    test('canceling it throws away what arrives', () async {
      http.answer('http://e.com/a.zip', <int>[1, 2, 3]);
      final String id = (await service.download(source('http://e.com/a.zip')))!
          .id;
      await service.cancel(id);
      await settle();
      await settle();
      expect(item(id).status, DownloadStatus.canceled);
      expect(files.data['downloads'], isNull);
    });

    test('deleting it deletes its file', () async {
      http.answer('http://e.com/a.zip', <int>[1, 2, 3]);
      final String id = (await service.download(source('http://e.com/a.zip')))!
          .id;
      await settle();
      await settle();
      expect(files.data['downloads'], isNotEmpty);
      await service.delete(id);
      expect(files.data['downloads'], isEmpty);
      expect(downloads.byId(id), isNull);
    });
  });

  group('the blob path', () {
    Map<String, Object?> start(
      String id,
      int size, {
      String name = 'data.txt',
    }) => <String, Object?>{
      'type': 'start',
      'id': id,
      'name': name,
      'mime': 'text/plain',
      'size': size,
    };

    Map<String, Object?> chunk(String id, int index, List<int> bytes) =>
        <String, Object?>{
          'type': 'chunk',
          'id': id,
          'index': index,
          'data': base64Encode(bytes),
        };

    test('a blob becomes a finished download in the app\'s storage', () async {
      expect(await service.handleBlobMessage(start('b1abcdef', 3)), 'ok');
      expect(downloads.byId('blob-b1abcdef')!.status, DownloadStatus.running);
      expect(downloads.byId('blob-b1abcdef')!.totalBytes, 3);
      expect(
        await service.handleBlobMessage(chunk('b1abcdef', 0, <int>[7, 8, 9])),
        'ok',
      );
      expect(
        await service.handleBlobMessage(<String, Object?>{
          'type': 'end',
          'id': 'b1abcdef',
        }),
        'ok',
      );
      await settle();
      final DownloadItem done = item('blob-b1abcdef');
      expect(done.status, DownloadStatus.completed);
      expect(done.tier, DownloadTier.blob);
      expect(done.fileName, 'data.txt');
      expect(done.url, 'blob:');
      expect(done.savedPath, '/files/downloads/blob-b1abcdef-data.txt');
      expect(done.canRetry, isFalse);
    });

    test(
      'a blob over the ceiling is refused with a clear, final error',
      () async {
        expect(
          await service.handleBlobMessage(
            start('b2abcdef', AppConstants.blobCeilingBytes + 1),
          ),
          'abort',
        );
        await settle();
        final DownloadItem refused = item('blob-b2abcdef');
        expect(refused.status, DownloadStatus.failed);
        expect(refused.failure, DownloadFailure.blobTooLarge);
        expect(refused.failure!.code, 'download.blob_too_large');
        expect(refused.canRetry, isFalse);
        expect(files.data['downloads'], isNull);
      },
    );

    test('a blob of exactly the ceiling is accepted', () async {
      expect(
        await service.handleBlobMessage(
          start('b3abcdef', AppConstants.blobCeilingBytes),
        ),
        'ok',
      );
    });

    test(
      'a page cannot replace an earlier download by reusing its id',
      () async {
        await service.handleBlobMessage(start('b4abcdef', 1));
        await service.handleBlobMessage(chunk('b4abcdef', 0, <int>[1]));
        await service.handleBlobMessage(<String, Object?>{
          'type': 'end',
          'id': 'b4abcdef',
        });
        await settle();
        expect(await service.handleBlobMessage(start('b4abcdef', 5)), 'abort');
        expect(item('blob-b4abcdef').totalBytes, 1);
      },
    );

    test('the name the page gives is made safe and unique', () async {
      await service.handleBlobMessage(
        start('b5abcdef', 0, name: '../../x\u202Efdp.exe'),
      );
      await service.handleBlobMessage(
        start('b6abcdef', 0, name: '../../x\u202Efdp.exe'),
      );
      expect(item('blob-b5abcdef').fileName, 'xfdp.exe');
      expect(item('blob-b6abcdef').fileName, 'xfdp (1).exe');
    });

    test('canceling stops a blob that is arriving', () async {
      await service.handleBlobMessage(start('b7abcdef', 4));
      await service.cancel('blob-b7abcdef');
      expect(item('blob-b7abcdef').status, DownloadStatus.canceled);
      expect(
        await service.handleBlobMessage(
          chunk('b7abcdef', 0, <int>[1, 2, 3, 4]),
        ),
        'abort',
      );
    });

    test('deleting a blob download deletes its file', () async {
      await service.handleBlobMessage(start('b8abcdef', 1));
      await service.handleBlobMessage(chunk('b8abcdef', 0, <int>[1]));
      await service.handleBlobMessage(<String, Object?>{
        'type': 'end',
        'id': 'b8abcdef',
      });
      await settle();
      expect(files.data['downloads'], isNotEmpty);
      await service.delete('blob-b8abcdef');
      expect(files.data['downloads'], isEmpty);
    });

    test('a blob address is passed to the page to send', () async {
      final DownloadItem? result = await service.download(
        source('blob:https://e.com/1234', name: 'x.bin'),
      );
      expect(result, isNull);
      expect(blobRequests.single.$1, Uri.parse('blob:https://e.com/1234'));
      expect(blobRequests.single.$2, 'x.bin');
    });

    test('where the page cannot be asked, a blob is not supported', () async {
      service.dispose();
      service = make(withBlobRequest: false)..start();
      await expectLater(
        service.download(source('data:text/plain;base64,aGk=')),
        throwsA(isA<DownloadException>()),
      );
    });
  });

  test(
    'a download that was running when the app closed is not left running',
    () async {
      final DownloadItem running = DownloadItem(
        id: 'dold',
        url: 'http://e.com/a.zip',
        fileName: 'a.zip',
        tier: DownloadTier.foreground,
        status: DownloadStatus.running,
        createdAt: DateTime.utc(2026, 12, 1),
      );
      db.rows['dold'] = running.toRow();
      await downloads.load();
      expect(item('dold').status, DownloadStatus.failed);
      expect(item('dold').failure, DownloadFailure.interrupted);
      expect(Uint8List(0), isEmpty);
    },
  );
}
