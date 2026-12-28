import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/download_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/providers/downloads_provider.dart';
import 'package:tahorbrowser/core/providers/site_settings_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/download_service.dart';
import 'package:tahorbrowser/core/services/engine_host_service.dart';
import 'package:tahorbrowser/core/services/site_settings_service.dart';
import 'package:tahorbrowser/core/services/tab_lifecycle_service.dart';
import 'package:tahorbrowser/core/storage/webview_state_store.dart';
import 'package:tahorbrowser/core/services/thumbnail_cache.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';

import 'engine_host_service_test.dart' show FakePresenter;
import 'support/blocklist_support.dart';
import 'support/fakes.dart';

void main() {
  late FakeBrowserEngine engine;
  late FakeDownloadEngine downloadEngine;
  late TabsProvider tabs;
  late SiteSettingsProvider sites;
  late EngineHostService host;
  late FakePresenter presenter;
  late DownloadsProvider downloads;
  late DownloadService service;
  late FakeCookieStore cookies;
  late FakeFileStore files;
  int ids = 0;
  int downloadIds = 0;

  setUp(() {
    ids = 0;
    downloadIds = 0;
    engine = FakeBrowserEngine();
    downloadEngine = FakeDownloadEngine();
    cookies = FakeCookieStore();
    files = FakeFileStore();
    tabs = TabsProvider(
      engine: engine,
      searchEngine: () => AppConstants.engineById('duckduckgo'),
      idGenerator: () => 't${ids++}',
    );
    sites = SiteSettingsProvider(
      service: SiteSettingsService(FakeSiteDatabase(), PersistenceGuard()),
      tabs: tabs,
    );
    host = EngineHostService(
      engine: engine,
      tabs: tabs,
      sites: sites,
      permissions: FakePermissions(),
      fullscreen: FakeFullscreen(),
      lifecycle: TabLifecycleService(
        tabs: tabs,
        engine: engine,
        states: WebViewStateStore(files),
        thumbnails: ThumbnailCache(files),
        guard: PersistenceGuard(),
      ),
    );
    presenter = FakePresenter();
    host.attachPresenter(presenter);
    downloads = DownloadsProvider(FakeDownloadsDatabase(), PersistenceGuard());
    service = DownloadService(
      engine: downloadEngine,
      cookies: cookies,
      http: FakeHttpClient(),
      files: files,
      downloads: downloads,
      isIos: false,
      userAgent: () => 'DefaultAgent/1',
      requestBlob: host.requestBlobFromPage,
      confirmResend: host.confirmResend,
      confirm: host.confirmDownload,
      requestResend: host.resendFormFromPage,
      idGenerator: () => 'd${downloadIds++}',
    )..start();
    host.attachDownloads(service, downloads);
    tabs.handleEvent(PageStarted('t0', Uri.parse('https://shop.example/page')));
  });

  tearDown(() {
    service.dispose();
    downloads.dispose();
    host.dispose();
    sites.dispose();
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  DownloadOffer offer(
    String url, {
    String? userAgent = 'WebViewAgent/2',
    String? name,
    int? length,
  }) => DownloadOffer(
    url: Uri.parse(url),
    userAgent: userAgent,
    suggestedFilename: name,
    contentLength: length,
    mimeType: 'application/zip',
  );

  test(
    'a download request starts a download with the page as referer',
    () async {
      cookies.byHost['files.example'] = 's=1';
      await host.downloadRequested(
        't0',
        offer('https://files.example/a.zip', name: 'a.zip', length: 900),
      );
      final DownloadRequest request = downloadEngine.started.single;
      expect(request.fileName, 'a.zip');
      expect(request.headers, <String, String>{
        'Cookie': 's=1',
        'User-Agent': 'WebViewAgent/2',
        'Referer': 'https://shop.example/page',
      });
      expect(presenter.downloadPrompts.single.fileName, 'a.zip');
      expect(presenter.downloadPrompts.single.sizeBytes, 900);
      expect(presenter.downloadPrompts.single.host, 'files.example');
      expect(presenter.progressShown, <String>['d0']);
      expect(downloads.value.single.totalBytes, 900);
    },
  );

  test(
    'a link that is a file leaves the tab on its page, in either order',
    () async {
      final String id = tabs.value.activeTab.id;
      final Uri page = Uri.parse('https://site.example/list');
      final Uri file = Uri.parse('https://files.example/a.zip');
      for (final bool finishedFirst in <bool>[true, false]) {
        tabs
          ..handleEvent(PageStarted(id, page))
          ..handleEvent(PageFinished(id, page))
          ..handleEvent(PageStarted(id, file));
        if (finishedFirst) {
          tabs.handleEvent(PageFinished(id, file));
        }
        tabs.downloadStarted(id, file);
        tabs.handleEvent(PageFinished(id, file));
        expect(tabs.value.activeTab.url, page.toString());
      }
    },
  );

  test('a file opened in a fresh tab leaves it blank', () {
    final String id = tabs.value.activeTab.id;
    final Uri file = Uri.parse('https://files.example/a.zip');
    tabs.handleEvent(PageStarted(id, file));
    expect(tabs.downloadStarted(id, file), isNull);
    expect(tabs.value.activeTab.isBlank, isTrue);
  });

  test('saying no starts nothing', () async {
    presenter.saveAnswer = false;
    await host.downloadRequested('t0', offer('https://files.example/a.zip'));
    expect(downloadEngine.started, isEmpty);
    expect(downloads.value, isEmpty);
    expect(presenter.progressShown, isEmpty);
  });

  test('a blob is asked about before any of it is taken', () async {
    Future<String> start() => host.blobMessage('t0', <String, Object?>{
      'type': 'start',
      'id': 'abcdef1',
      'name': 'export.csv',
      'mime': 'text/csv',
      'size': 4,
    });
    presenter.saveAnswer = false;
    expect(await start(), 'abort');
    expect(downloads.value, isEmpty);
    presenter.saveAnswer = true;
    expect(await start(), 'ok');
    expect(presenter.downloadPrompts.last.fileName, 'export.csv');
    expect(presenter.downloadPrompts.last.host, isNull);
    expect(downloads.value.single.status, DownloadStatus.running);
  });

  test(
    'a finished blob is moved to shared storage and renamed to match',
    () async {
      downloadEngine.publishTo = '/storage/emulated/0/Download/x (1).bin';
      await host.blobMessage('t0', <String, Object?>{
        'type': 'start',
        'id': 'abcdef2',
        'name': 'x.bin',
        'size': 2,
      });
      await host.blobMessage('t0', <String, Object?>{
        'type': 'chunk',
        'id': 'abcdef2',
        'index': 0,
        'data': base64Encode(<int>[1, 2]),
      });
      await host.blobMessage('t0', <String, Object?>{
        'type': 'end',
        'id': 'abcdef2',
      });
      await settle();
      await settle();
      final DownloadItem item = downloads.value.single;
      expect(downloadEngine.published.single.$2, 'x.bin');
      expect(item.savedPath, '/storage/emulated/0/Download/x (1).bin');
      expect(item.fileName, 'x (1).bin');

      await service.delete(item.id);
      expect(downloadEngine.deletedFiles, isEmpty, reason: 'list only');
    },
  );

  test(
    'the file goes too when that is chosen, and a failure is told',
    () async {
      await host.downloadRequested('t0', offer('https://f.example/a.zip'));
      downloadEngine.report(
        const EngineStatus(
          'd0',
          EngineState.completed,
          savedPath: '/storage/emulated/0/Download/a.zip',
        ),
      );
      await settle();
      await settle();
      downloadEngine.canDeleteFile = false;
      expect(await service.delete('d0', deleteFile: true), isFalse);
      expect(downloadEngine.deletedFiles, hasLength(1));
    },
  );

  test('without a user agent from the web view the default is used', () async {
    await host.downloadRequested(
      't0',
      offer('https://files.example/a.zip', userAgent: null),
    );
    expect(
      downloadEngine.started.single.headers['User-Agent'],
      'DefaultAgent/1',
    );
  });

  test('a size of zero or less is no size', () async {
    await host.downloadRequested(
      't0',
      offer('https://files.example/a.zip', length: -1),
    );
    expect(downloads.value.single.totalBytes, isNull);
  });

  test('what cannot be downloaded is said, and nothing starts', () async {
    await host.downloadRequested('t0', offer('ftp://files.example/a.zip'));
    await host.downloadRequested('t0', offer('https://v.example/a.m3u8'));
    expect(
      presenter.notices.map(((DownloadNotice, String?) n) => n.$1),
      <DownloadNotice>[
        DownloadNotice.notSupported,
        DownloadNotice.notSupported,
      ],
    );
    expect(downloadEngine.started, isEmpty);
    expect(downloads.value, isEmpty);
  });

  test('a download is saved, and the person is told', () async {
    await host.downloadRequested(
      't0',
      offer('https://f.example/a.zip', name: 'a.zip'),
    );
    presenter.notices.clear();
    downloadEngine.report(
      EngineStatus('d0', EngineState.completed, savedPath: '/Download/a.zip'),
    );
    await settle();
    await settle();
    expect(presenter.notices.single, (DownloadNotice.saved, 'a.zip'));
  });

  test('a download that fails is said, by what went wrong', () async {
    await host.downloadRequested(
      't0',
      offer('https://f.example/a.zip', name: 'a.zip'),
    );
    presenter.notices.clear();
    downloadEngine.report(
      const EngineStatus('d0', EngineState.failed, httpStatus: 500),
    );
    await settle();
    await settle();
    expect(presenter.notices.single, (DownloadNotice.failed, 'a.zip'));
  });

  test('each change is told once', () async {
    await host.downloadRequested(
      't0',
      offer('https://f.example/a.zip', name: 'a.zip'),
    );
    presenter.notices.clear();
    downloadEngine.report(const EngineStatus('d0', EngineState.running));
    await settle();
    await settle();
    downloadEngine.report(const EngineStatus('d0', EngineState.completed));
    await settle();
    await settle();
    expect(presenter.notices, hasLength(1));
  });

  group('blobs from the page', () {
    Map<String, Object?> start(String id, int size) => <String, Object?>{
      'type': 'start',
      'id': id,
      'name': 'x.csv',
      'mime': 'text/csv',
      'size': size,
    };

    test('a blob is saved and told about', () async {
      expect(await host.blobMessage('t0', start('b1abcdef', 2)), 'ok');
      expect(
        await host.blobMessage('t0', <String, Object?>{
          'type': 'chunk',
          'id': 'b1abcdef',
          'index': 0,
          'data': base64Encode(<int>[1, 2]),
        }),
        'ok',
      );
      await host.blobMessage('t0', <String, Object?>{
        'type': 'end',
        'id': 'b1abcdef',
      });
      await settle();
      await settle();
      expect(presenter.notices.last, (DownloadNotice.saved, 'x.csv'));
    });

    test('a blob over the limit is told as too large', () async {
      expect(
        await host.blobMessage(
          't0',
          start('b2abcdef', AppConstants.blobCeilingBytes + 1),
        ),
        'abort',
      );
      await settle();
      await settle();
      expect(presenter.notices.last, (DownloadNotice.tooLarge, 'x.csv'));
    });

    test('a message that is not about a blob is not answered', () async {
      expect(await host.blobMessage('t0', 'hello'), 'abort');
    });

    test('a blob link the web view reports is read from the page', () async {
      await host.downloadRequested(
        't0',
        offer('blob:https://shop.example/1234', name: 'x.bin'),
      );
      expect(engine.scripts.single, startsWith('t0: '));
      expect(
        engine.scripts.single,
        contains('__tahorBlobFetch("blob:https://shop.example/1234", "x.bin")'),
      );
    });
  });

  group('a file that a form answered with', () {
    Future<void> formSent() => host.blobMessage('t0', <String, Object?>{
      'type': 'form',
      'action': 'https://shop.example/export',
    });

    test('is asked for again only after the person says yes', () async {
      await formSent();
      presenter.resendAnswer = true;
      await host.downloadRequested(
        't0',
        offer('https://shop.example/export', name: 'report.csv'),
      );
      expect(downloadEngine.started, isEmpty);
      expect(engine.scripts.single, startsWith('t0: '));
      expect(
        engine.scripts.single,
        contains(
          '__tahorResendForm("https://shop.example/export", "report.csv")',
        ),
      );
    });

    test('is left alone when the person says no', () async {
      await formSent();
      presenter.resendAnswer = false;
      await host.downloadRequested('t0', offer('https://shop.example/export'));
      expect(engine.scripts, isEmpty);
      expect(downloadEngine.started, isEmpty);
      expect(presenter.notices, isEmpty);
    });

    test('that the page could not send is told', () async {
      await host.blobMessage('t0', <String, Object?>{
        'type': 'noresend',
        'action': 'https://shop.example/export',
      });
      expect(presenter.notices.single.$1, DownloadNotice.resendFailed);
    });
  });

  test('without downloads attached a request does nothing', () async {
    final EngineHostService bare = EngineHostService(
      engine: engine,
      tabs: tabs,
      sites: sites,
      permissions: FakePermissions(),
      fullscreen: FakeFullscreen(),
      lifecycle: TabLifecycleService(
        tabs: tabs,
        engine: engine,
        states: WebViewStateStore(files),
        thumbnails: ThumbnailCache(files),
        guard: PersistenceGuard(),
      ),
    );
    addTearDown(bare.dispose);
    await bare.downloadRequested('t0', offer('https://f.example/a.zip'));
    expect(await bare.blobMessage('t0', <String, Object?>{}), 'abort');
    expect(downloadEngine.started, isEmpty);
  });
}
