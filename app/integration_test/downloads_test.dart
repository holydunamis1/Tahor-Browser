import 'dart:async';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/models/js_dialog.dart';
import 'package:tahorbrowser/core/models/permission_decision.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/download_service.dart';
import 'package:tahorbrowser/core/services/engine_host_service.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// Answers the app's questions, and keeps what it was told.
class DownloadPresenter implements HostPresenter {
  @override
  Future<bool> askDownload(DownloadPrompt prompt) async => true;

  @override
  void showDownloadProgress(String id) {}

  final List<(DownloadNotice, String?)> notices = <(DownloadNotice, String?)>[];
  int questions = 0;

  @override
  void showDownloadNotice(DownloadNotice notice, {String? fileName}) =>
      notices.add((notice, fileName));

  @override
  Future<bool> askResendForm({required String host, String? fileName}) async {
    questions++;
    return true;
  }

  @override
  void showPressMenu(LongPressTarget target) {}

  @override
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  }) async => null;

  @override
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  }) async => null;

  @override
  void showPdf(Uri url) {}

  @override
  void pageRecovered() {}
}

/// Downloads on a real device: the real engine, the web view's cookies, a
/// server that can be paused and resumed, a form that answers with a file and
/// blobs made by a page.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() async {
    await LiveApp.resetStorage(platform);
    await CookieManager.instance().deleteAllCookies();
    server.fileRequests.clear();
    server.rangeRequests.clear();
    server.posts.clear();
  });

  /// The app, started with no downloads listed: the list is stored, so what an
  /// earlier test left would otherwise be taken for this test's own.
  Future<LiveApp> launch(WidgetTester tester) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    for (final DownloadItem item in List<DownloadItem>.of(
      app.deps.downloads.value,
    )) {
      await app.deps.downloadService.delete(item.id, deleteFile: true);
    }
    expect(app.deps.downloads.value, isEmpty);
    return app;
  }

  DownloadItem? itemWhere(LiveApp app, bool Function(DownloadItem) test) {
    for (final DownloadItem item in app.deps.downloads.value) {
      if (test(item)) {
        return item;
      }
    }
    return null;
  }

  Future<DownloadItem> waitFor(
    WidgetTester tester,
    LiveApp app,
    String id,
    DownloadStatus status,
  ) async {
    await pumpUntil(
      tester,
      () => app.deps.downloads.byId(id)?.status == status,
      what: () =>
          'download $id to be ${status.name}; it is '
          '${app.deps.downloads.byId(id)?.status.name} '
          '(${app.deps.downloads.byId(id)?.failure?.code})',
    );
    return app.deps.downloads.byId(id)!;
  }

  testWidgets('a download behind a sign-in is saved with the cookies', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      final Uri url = server.uri('/files/secret.bin');
      await CookieManager.instance().setCookie(
        url: WebUri(url.toString()),
        name: 'session',
        value: 'ok',
        path: '/',
      );
      final DownloadItem started = (await app.deps.downloadService.download(
        DownloadSource(
          url: url,
          userAgent: 'TahorTest/1.0',
          referer: server.uri('/a'),
        ),
        ask: false,
      ))!;
      expect(started.tier, DownloadTier.background);
      final DownloadItem done = await waitFor(
        tester,
        app,
        started.id,
        DownloadStatus.completed,
      );
      expect(done.fileName, 'secret.bin');
      expect(done.savedPath, isNotNull);
      final Map<String, String?> request = server.fileRequests.last;
      expect(request['cookie'], contains('session=ok'));
      expect(request['user-agent'], 'TahorTest/1.0');
      expect(request['referer'], server.uri('/a').toString());
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('the same download without the cookie fails as an HTTP error', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      final DownloadItem started = (await app.deps.downloadService.download(
        DownloadSource(url: server.uri('/files/secret.bin')),
        ask: false,
      ))!;
      final DownloadItem failed = await waitFor(
        tester,
        app,
        started.id,
        DownloadStatus.failed,
      );
      expect(failed.failure, DownloadFailure.http);
      expect(failed.canRetry, isTrue);
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a missing file fails, and can be asked for again', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      final DownloadItem started = (await app.deps.downloadService.download(
        DownloadSource(url: server.uri('/files/missing.bin')),
        ask: false,
      ))!;
      final DownloadItem failed = await waitFor(
        tester,
        app,
        started.id,
        DownloadStatus.failed,
      );
      expect(failed.failure, DownloadFailure.http);
      final DownloadItem? again = await app.deps.downloadService.retry(
        started.id,
      );
      expect(again, isNotNull);
      expect(app.deps.downloads.byId(started.id), isNull);
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a download pauses, resumes where it stopped, and finishes', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      final DownloadItem started = (await app.deps.downloadService.download(
        DownloadSource(url: server.uri('/files/big.bin')),
        ask: false,
      ))!;
      await pumpUntil(
        tester,
        () {
          final DownloadItem? item = app.deps.downloads.byId(started.id);
          return item != null &&
              item.status == DownloadStatus.running &&
              item.resumable &&
              // Half the file, over 1 MiB. The downloader retries a failed
              // attempt, and keeps what it had only above that; below it a
              // pause during the retry finds nothing to resume.
              app.deps.downloads.progressOf(started.id).value.receivedBytes >
                  FixtureServer.bigSize ~/ 2;
        },
        what: () =>
            'the download to run and be resumable; it is '
            '${app.deps.downloads.byId(started.id)?.status.name}, resumable '
            '${app.deps.downloads.byId(started.id)?.resumable}',
      );
      await app.deps.downloadService.pause(started.id);
      await waitFor(tester, app, started.id, DownloadStatus.paused);
      expect(app.deps.downloads.byId(started.id)!.canResume, isTrue);

      await app.deps.downloadService.resume(started.id);
      final DownloadItem done = await waitFor(
        tester,
        app,
        started.id,
        DownloadStatus.completed,
      );
      expect(done.totalBytes, FixtureServer.bigSize);
      expect(
        server.rangeRequests.whereType<String>(),
        isNotEmpty,
        reason: 'it carried on from where it stopped, not from the start',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a download that is canceled is listed as canceled', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      final DownloadItem started = (await app.deps.downloadService.download(
        DownloadSource(url: server.uri('/files/big.bin')),
        ask: false,
      ))!;
      await pumpUntil(
        tester,
        () =>
            app.deps.downloads.byId(started.id)?.status ==
            DownloadStatus.running,
        what: 'the download to start running',
      );
      await app.deps.downloadService.cancel(started.id);
      await waitFor(tester, app, started.id, DownloadStatus.canceled);
    } finally {
      await app.shutDown(tester);
    }
  });

  Future<void> load(WidgetTester tester, TabsProvider tabs, String path) async {
    tabs.navigate(server.uri(path).toString());
    await pumpUntil(
      tester,
      () =>
          tabs.activeTab.url == server.uri(path).toString() &&
          !tabs.value.activeRuntime.isLoading &&
          (tabs.activeTab.title ?? '').isNotEmpty,
      what: '$path to load',
    );
    await pumpFor(tester, const Duration(seconds: 1));
  }

  Future<void> blobTest(WidgetTester tester, String path, int size) async {
    final LiveApp app = await launch(tester);
    final DownloadPresenter presenter = DownloadPresenter();
    try {
      app.deps.engineHost.attachPresenter(presenter);
      await load(tester, app.deps.tabs, path);
      await tester.tapAt(tester.getCenter(find.byType(InAppWebView).first));
      try {
        await pumpUntil(
          tester,
          () =>
              itemWhere(
                app,
                (DownloadItem i) =>
                    i.fileName == 'made.bin' &&
                    i.status == DownloadStatus.completed,
              ) !=
              null,
          timeout: const Duration(seconds: 90),
          what: 'the blob to be saved',
        );
      } on TestFailure {
        // What the page and the app saw, so a failure explains itself.
        final Object? page = await app.deps.engine.evaluate(
          app.deps.tabs.activeTab.id,
          'JSON.stringify({stage: window.__stage, errs: window.__errs, '
          'activeAtClick: window.__active, '
          'script: !!window.__tahorBlobCapture, '
          'handler: typeof (window.flutter_inappwebview && '
          'window.flutter_inappwebview.callHandler), '
          'clickPatched: String(HTMLAnchorElement.prototype.click).length, '
          'activation: navigator.userActivation ? '
          '[navigator.userActivation.isActive, '
          'navigator.userActivation.hasBeenActive] : null})',
        );
        // ignore: avoid_print
        print('error: blob-diag page=$page');
        for (final DownloadItem i in app.deps.downloads.value) {
          // ignore: avoid_print
          print(
            'error: blob-diag item ${i.fileName} ${i.status.name} ${i.tier.name} ${i.failure?.code}',
          );
        }
        // ignore: avoid_print
        print('error: blob-diag notices ${presenter.notices}');
        rethrow;
      }
      final DownloadItem saved = itemWhere(
        app,
        (DownloadItem i) => i.fileName == 'made.bin',
      )!;
      expect(saved.tier, DownloadTier.blob);
      expect(saved.totalBytes, size);
      expect(
        saved.isInSharedStorage,
        isTrue,
        reason: 'in the Downloads folder, not the app: ${saved.savedPath}',
      );
      final File file = File(saved.savedPath!);
      expect(await file.length(), size);
      // The first and last bytes are the page's pattern, and no part file is
      // left behind.
      final RandomAccessFile reader = await file.open();
      final List<int> head = await reader.read(8);
      await reader.setPosition(size - 4);
      final List<int> tail = await reader.read(4);
      await reader.close();
      expect(head, <int>[for (int i = 0; i < 8; i++) FixtureServer.byteAt(i)]);
      expect(tail, <int>[
        for (int i = size - 4; i < size; i++) FixtureServer.byteAt(i),
      ]);
      expect(
        Directory(file.parent.path)
            .listSync()
            .map((FileSystemEntity e) => e.path)
            .where((String p) => p.endsWith('.part')),
        isEmpty,
      );
      expect(
        presenter.notices.map(((DownloadNotice, String?) n) => n.$1),
        contains(DownloadNotice.saved),
      );
    } finally {
      await app.shutDown(tester);
    }
  }

  testWidgets('a blob a page makes is saved whole', (
    WidgetTester tester,
  ) async {
    await blobTest(tester, '/blob-5mb', 5 * 1024 * 1024);
  });

  testWidgets('a blob the page is asked for by address is saved', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      app.deps.engineHost.attachPresenter(DownloadPresenter());
      await load(tester, app.deps.tabs, '/a');
      // No click: the app asks the page to send a blob, as it does when the
      // web view reports a blob address.
      await app.deps.engine.evaluate(
        app.deps.tabs.activeTab.id,
        "window.__tahorBlobFetch(URL.createObjectURL(new Blob(['hello'], "
        "{type: 'text/plain'})), 'hi.txt');",
      );
      await pumpUntil(
        tester,
        () => app.deps.downloads.value.any(
          (DownloadItem i) =>
              i.fileName == 'hi.txt' && i.status == DownloadStatus.completed,
        ),
        what: () =>
            'hi.txt to be saved; list ${app.deps.downloads.value.map((i) => '${i.fileName}:${i.status.name}:${i.failure?.code}')}',
      );
      final DownloadItem saved = itemWhere(
        app,
        (DownloadItem i) => i.fileName == 'hi.txt',
      )!;
      expect(await File(saved.savedPath!).readAsString(), 'hello');
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a blob of 25 MB, over the old limit, is saved whole', (
    WidgetTester tester,
  ) async {
    await blobTest(tester, '/blob-25mb', 25 * 1024 * 1024);
  });

  testWidgets('a file a form answers with is saved after a yes', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    final DownloadPresenter presenter = DownloadPresenter();
    try {
      app.deps.engineHost.attachPresenter(presenter);
      await load(tester, app.deps.tabs, '/form-page');
      await tester.tapAt(tester.getCenter(find.byType(InAppWebView).first));
      await pumpUntil(
        tester,
        () =>
            itemWhere(
              app,
              (DownloadItem i) =>
                  i.fileName == 'report.csv' &&
                  i.status == DownloadStatus.completed,
            ) !=
            null,
        timeout: const Duration(minutes: 1),
        what: () =>
            'the form\'s file to be saved; asked ${presenter.questions} '
            'times; posts ${server.posts.length}; notices ${presenter.notices}; '
            'list ${app.deps.downloads.value.map((i) => '${i.fileName}:${i.status.name}')}',
      );
      expect(presenter.questions, 1);
      expect(
        server.posts,
        hasLength(2),
        reason: 'once by the page, once more after the yes',
      );
      expect(server.posts.last, contains('from=2026-01-01'));
      final DownloadItem saved = itemWhere(
        app,
        (DownloadItem i) => i.fileName == 'report.csv',
      )!;
      expect(saved.tier, DownloadTier.blob);
      expect(saved.isInSharedStorage, isTrue, reason: '${saved.savedPath}');
      expect(await File(saved.savedPath!).readAsString(), 'a,b\n1,2\n');
      // Deleting the file too really removes it from the Downloads folder.
      expect(
        await app.deps.downloadService.delete(saved.id, deleteFile: true),
        isTrue,
      );
      expect(File(saved.savedPath!).existsSync(), isFalse);
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('the real question is asked, and Save starts the download', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      await load(tester, app.deps.tabs, '/a');
      unawaited(
        app.deps.engine.evaluate(
          app.deps.tabs.activeTab.id,
          "window.__tahorBlobFetch(URL.createObjectURL(new Blob(['ok'], "
          "{type: 'text/plain'})), 'asked.txt');",
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Save').evaluate().isNotEmpty,
        what: 'the question',
      );
      expect(app.deps.downloads.value, isEmpty);
      await pumpFor(tester, const Duration(seconds: 1));
      await tester.tap(find.text('Save'));
      await pumpUntil(
        tester,
        () => app.deps.downloads.value.any(
          (DownloadItem i) =>
              i.fileName == 'asked.txt' && i.status == DownloadStatus.completed,
        ),
        what: 'asked.txt to be saved',
      );
      expect(app.deps.downloads.value.single.totalBytes, 2);
      await app.deps.downloadService.delete(
        app.deps.downloads.value.single.id,
        deleteFile: true,
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a link that is a file does not become the tab or history', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await launch(tester);
    try {
      app.deps.engineHost.attachPresenter(DownloadPresenter());
      await load(tester, app.deps.tabs, '/a');
      // The file is only for someone who is signed in.
      await CookieManager.instance().setCookie(
        url: WebUri(server.uri('/files/secret.bin').toString()),
        name: 'session',
        value: 'ok',
        path: '/',
      );
      await app.deps.history.clear();
      app.deps.tabs.navigate(server.uri('/files/secret.bin').toString());
      await pumpUntil(
        tester,
        () => app.deps.downloads.value.isNotEmpty,
        what: 'the download to be offered',
      );
      // Late page reports would arrive in this time.
      await pumpFor(tester, const Duration(seconds: 3));
      expect(app.deps.tabs.activeTab.url, server.uri('/a').toString());
      expect(
        app.deps.history.value.where((e) => e.url.contains('secret.bin')),
        isEmpty,
      );
      await app.deps.downloadService.delete(
        app.deps.downloads.value.first.id,
        deleteFile: true,
      );
    } finally {
      await app.shutDown(tester);
    }
  });
}
