import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/contracts/permissions.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/models/js_dialog.dart';
import 'package:tahorbrowser/core/models/permission_decision.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/models/tab_model.dart';
import 'package:tahorbrowser/core/providers/site_settings_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/engine_host_service.dart';
import 'package:tahorbrowser/core/services/site_settings_service.dart';
import 'package:tahorbrowser/core/services/tab_lifecycle_service.dart';
import 'package:tahorbrowser/core/services/thumbnail_cache.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/core/storage/webview_state_store.dart';

import 'support/fakes.dart';

/// Answers what the screen would ask the person.
class FakePresenter implements HostPresenter {
  final List<DownloadPrompt> downloadPrompts = <DownloadPrompt>[];
  final List<String> progressShown = <String>[];
  bool saveAnswer = true;

  @override
  Future<bool> askDownload(DownloadPrompt prompt) async {
    downloadPrompts.add(prompt);
    return saveAnswer;
  }

  @override
  void showDownloadProgress(String id) => progressShown.add(id);

  final List<String> shown = <String>[];
  final List<bool> offered = <bool>[];
  JsDialogResult? dialogAnswer = const JsDialogResult(accepted: true);
  PermissionDecision? permissionAnswer;
  int recovered = 0;

  @override
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  }) async {
    shown.add('${kind.name} $host $message');
    offered.add(offerPrevent);
    return dialogAnswer;
  }

  final List<String> asked = <String>[];

  @override
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  }) async {
    asked.add('$host ${kind.name}');
    return permissionAnswer;
  }

  final List<Uri> pdfs = <Uri>[];

  @override
  void showPdf(Uri url) => pdfs.add(url);

  final List<LongPressTarget> held = <LongPressTarget>[];

  @override
  void showPressMenu(LongPressTarget target) => held.add(target);

  @override
  void pageRecovered() => recovered++;

  final List<(DownloadNotice, String?)> notices = <(DownloadNotice, String?)>[];

  @override
  void showDownloadNotice(DownloadNotice notice, {String? fileName}) =>
      notices.add((notice, fileName));

  /// What the person answers when asked whether a form may be sent again.
  bool resendAnswer = true;

  @override
  Future<bool> askResendForm({required String host, String? fileName}) async =>
      resendAnswer;
}

void main() {
  late FakeBrowserEngine engine;
  late TabsProvider tabs;
  late SiteSettingsProvider sites;
  late FakePermissions permissions;
  late FakeFullscreen fullscreen;
  late FakeFileStore files;
  late TabLifecycleService lifecycle;
  late EngineHostService host;
  late FakePresenter presenter;
  int ids = 0;

  setUp(() {
    ids = 0;
    engine = FakeBrowserEngine();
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
    permissions = FakePermissions();
    fullscreen = FakeFullscreen();
    lifecycle = TabLifecycleService(
      tabs: tabs,
      engine: engine,
      states: WebViewStateStore(files),
      thumbnails: ThumbnailCache(files),
      guard: PersistenceGuard(),
    );
    host = EngineHostService(
      engine: engine,
      tabs: tabs,
      sites: sites,
      permissions: permissions,
      fullscreen: fullscreen,
      lifecycle: lifecycle,
    );
    presenter = FakePresenter();
    host.attachPresenter(presenter);
  });

  tearDown(() {
    host.dispose();
    sites.dispose();
  });

  JsDialogRequest dialog(String tabId, {String message = 'hi'}) =>
      JsDialogRequest(
        tabId: tabId,
        kind: JsDialogKind.alert,
        url: Uri.parse('https://example.com/p'),
        message: message,
      );

  group('JavaScript dialogs', () {
    test('the person answers, with the page host in the dialog', () async {
      final JsDialogResult r = await host.showJsDialog(dialog('t0'));
      expect(r.accepted, isTrue);
      expect(presenter.shown, <String>['alert example.com hi']);
    });

    test('a page in a tab nobody is looking at gets no dialog', () async {
      tabs.openTab();
      final JsDialogResult r = await host.showJsDialog(dialog('t0'));
      expect(r.accepted, isFalse);
      expect(presenter.shown, isEmpty);
    });

    test('with no screen attached a dialog is dismissed', () async {
      host.detachPresenter(presenter);
      expect((await host.showJsDialog(dialog('t0'))).accepted, isFalse);
    });

    test('a dismissed dialog is a refusal', () async {
      presenter.dialogAnswer = null;
      expect((await host.showJsDialog(dialog('t0'))).accepted, isFalse);
    });

    test('the third dialog offers to stop more, and stopping holds', () async {
      await host.showJsDialog(dialog('t0'));
      await host.showJsDialog(dialog('t0'));
      presenter.dialogAnswer = const JsDialogResult(
        accepted: true,
        prevent: true,
      );
      await host.showJsDialog(dialog('t0'));
      expect(presenter.offered, <bool>[false, false, true]);
      final int before = presenter.shown.length;
      expect((await host.showJsDialog(dialog('t0'))).accepted, isFalse);
      expect(presenter.shown.length, before);
    });

    test('a new page in the tab starts the count again', () async {
      presenter.dialogAnswer = const JsDialogResult(
        accepted: true,
        prevent: true,
      );
      await host.showJsDialog(dialog('t0'));
      host.pageStarted('t0');
      presenter.dialogAnswer = const JsDialogResult(accepted: true);
      expect((await host.showJsDialog(dialog('t0'))).accepted, isTrue);
    });
  });

  group('windows a page opens', () {
    NewWindowRequest request({bool gesture = true, int id = 7}) =>
        NewWindowRequest(
          openerTabId: 't0',
          windowId: id,
          url: Uri.parse('https://example.com/new'),
          hasGesture: gesture,
        );

    test('a tap opens a tab built as that window', () async {
      expect(await host.openWindow(request()), isTrue);
      expect(tabs.value.tabs, hasLength(2));
      final TabModel opened = tabs.value.activeTab;
      expect(tabs.hasPendingWindow(opened.id), isTrue);
      expect(tabs.configFor(opened).windowId, 7);
    });

    test('with no tap the window is refused', () async {
      expect(await host.openWindow(request(gesture: false)), isFalse);
      expect(tabs.value.tabs, hasLength(1));
    });

    test('a window from a private tab is private', () async {
      tabs.closeTab('t0');
      final String priv = tabs.openTab(isIncognito: true)!;
      final bool ok = await host.openWindow(
        NewWindowRequest(
          openerTabId: priv,
          windowId: 3,
          url: null,
          hasGesture: true,
        ),
      );
      expect(ok, isTrue);
      expect(tabs.value.activeTab.isIncognito, isTrue);
    });

    test('an unknown opener is refused', () async {
      expect(
        await host.openWindow(
          const NewWindowRequest(
            openerTabId: 'gone',
            windowId: 1,
            url: null,
            hasGesture: true,
          ),
        ),
        isFalse,
      );
    });

    test(
      'the window id is used once, by the first event of the view',
      () async {
        await host.openWindow(request());
        final String id = tabs.value.activeTab.id;
        tabs.handleEvent(PageStarted(id, Uri.parse('https://example.com/new')));
        expect(tabs.hasPendingWindow(id), isFalse);
        expect(tabs.configFor(tabs.value.activeTab).windowId, isNull);
      },
    );

    test('window.close closes a tab a page opened, and no other', () async {
      await host.openWindow(request());
      final String opened = tabs.value.activeTab.id;
      host.closeWindow('t0');
      expect(tabs.value.tabs, hasLength(2));
      host.closeWindow(opened);
      expect(tabs.value.tabs.map((TabModel t) => t.id), <String>['t0']);
    });
  });

  group('permissions', () {
    PermissionAsk ask(
      List<SitePermissionKind> kinds, {
      String tab = 't0',
      String origin = 'https://example.com/',
    }) => PermissionAsk(tabId: tab, origin: Uri.parse(origin), kinds: kinds);

    test('a stored yes goes through, once the system agrees', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) =>
            s.withPermission(SitePermissionKind.camera, SitePermission.allow),
      );
      permissions.statuses[SitePermissionKind.camera] =
          OsPermissionStatus.granted;
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[SitePermissionKind.camera]),
      );
      expect(got, <SitePermissionKind>{SitePermissionKind.camera});
      expect(presenter.asked, isEmpty);
    });

    test('a stored no is final and asks nothing', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.withPermission(
          SitePermissionKind.microphone,
          SitePermission.deny,
        ),
      );
      permissions.statuses[SitePermissionKind.microphone] =
          OsPermissionStatus.granted;
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[SitePermissionKind.microphone]),
      );
      expect(got, isEmpty);
      expect(presenter.asked, isEmpty);
      expect(permissions.requested, isEmpty);
    });

    test('with no stored answer the person is asked and it is kept', () async {
      presenter.permissionAnswer = const PermissionDecision(
        allow: true,
        remember: true,
      );
      permissions.onRequest[SitePermissionKind.location] =
          OsPermissionStatus.granted;
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[SitePermissionKind.location]),
      );
      expect(got, <SitePermissionKind>{SitePermissionKind.location});
      expect(presenter.asked, <String>['example.com location']);
      expect(sites.forHost('example.com').location, SitePermission.allow);
      expect(permissions.requested, <SitePermissionKind>[
        SitePermissionKind.location,
      ]);
    });

    test('a no that is not kept is not stored', () async {
      presenter.permissionAnswer = const PermissionDecision(
        allow: false,
        remember: false,
      );
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[SitePermissionKind.camera]),
      );
      expect(got, isEmpty);
      expect(sites.forHost('example.com').camera, SitePermission.ask);
      expect(permissions.requested, isEmpty);
    });

    test('a dismissed prompt is a refusal that is not stored', () async {
      presenter.permissionAnswer = null;
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[SitePermissionKind.camera]),
      );
      expect(got, isEmpty);
      expect(sites.forHost('example.com').camera, SitePermission.ask);
    });

    test('the site may say yes while the system says no', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) =>
            s.withPermission(SitePermissionKind.camera, SitePermission.allow),
      );
      permissions.onRequest[SitePermissionKind.camera] =
          OsPermissionStatus.denied;
      expect(
        await host.requestPermissions(
          ask(<SitePermissionKind>[SitePermissionKind.camera]),
        ),
        isEmpty,
      );
      expect(permissions.requested, <SitePermissionKind>[
        SitePermissionKind.camera,
      ]);
    });

    test('a refusal for good is not asked again', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) =>
            s.withPermission(SitePermissionKind.camera, SitePermission.allow),
      );
      permissions.statuses[SitePermissionKind.camera] =
          OsPermissionStatus.permanentlyDenied;
      expect(
        await host.requestPermissions(
          ask(<SitePermissionKind>[SitePermissionKind.camera]),
        ),
        isEmpty,
      );
      expect(permissions.requested, isEmpty);
    });

    test('camera and microphone are answered one by one', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s
            .withPermission(SitePermissionKind.camera, SitePermission.allow)
            .withPermission(SitePermissionKind.microphone, SitePermission.deny),
      );
      permissions.statuses[SitePermissionKind.camera] =
          OsPermissionStatus.granted;
      final Set<SitePermissionKind> got = await host.requestPermissions(
        ask(<SitePermissionKind>[
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        ]),
      );
      expect(got, <SitePermissionKind>{SitePermissionKind.camera});
    });

    test('with no screen, or from a hidden tab, nothing is asked', () async {
      host.detachPresenter(presenter);
      expect(
        await host.requestPermissions(
          ask(<SitePermissionKind>[SitePermissionKind.camera]),
        ),
        isEmpty,
      );
      host.attachPresenter(presenter);
      tabs.openTab();
      expect(
        await host.requestPermissions(
          ask(<SitePermissionKind>[SitePermissionKind.camera]),
        ),
        isEmpty,
      );
      expect(presenter.asked, isEmpty);
    });

    test('a page with no address gets nothing', () async {
      expect(
        await host.requestPermissions(
          const PermissionAsk(
            tabId: 't0',
            origin: null,
            kinds: <SitePermissionKind>[SitePermissionKind.camera],
          ),
        ),
        isEmpty,
      );
    });
  });

  group('PDF addresses', () {
    test('the showing tab opens the viewer', () {
      host.openPdf('t0', Uri.parse('https://example.com/a.pdf'));
      expect(presenter.pdfs, <Uri>[Uri.parse('https://example.com/a.pdf')]);
    });

    test('a tab nobody is looking at does not', () {
      tabs.openTab();
      host.openPdf('t0', Uri.parse('https://example.com/a.pdf'));
      host.openPdf('gone', Uri.parse('https://example.com/a.pdf'));
      expect(presenter.pdfs, isEmpty);
    });

    test('with no screen attached nothing happens', () {
      host.detachPresenter(presenter);
      host.openPdf('t0', Uri.parse('https://example.com/a.pdf'));
      expect(presenter.pdfs, isEmpty);
    });
  });

  group('certificates', () {
    test('no exception until the person makes one, then by host', () {
      final Uri url = Uri.parse('https://www.bad.example/x');
      expect(host.isCertificateAllowed(url), isFalse);
      host.allowCertificate('bad.example');
      expect(host.isCertificateAllowed(url), isTrue);
      expect(
        host.isCertificateAllowed(Uri.parse('https://other.example/')),
        isFalse,
      );
    });

    test('continuing makes the exception, forgets refusals, reloads', () async {
      final Uri url = Uri.parse('https://bad.example/');
      host.certificateRefused('t0', url, 'expired');
      await host.continueDespiteCertificate('t0', 'bad.example');
      expect(host.isCertificateAllowed(url), isTrue);
      expect(tabs.value.suggestionOf('t0'), isNull);
      expect(
        engine.calls,
        containsAllInOrder(<String>['forgetCertificates t0', 'reload t0']),
      );
    });

    test('continuing loads the address the tab was going to', () async {
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://bad.example/x')));
      host.certificateRefused('t0', Uri.parse('https://bad.example/'), 'x');
      await host.continueDespiteCertificate('t0', 'bad.example');
      expect(engine.calls, contains('load t0 https://bad.example/x'));
      expect(engine.calls, isNot(contains('reload t0')));
    });

    test('a refused certificate puts the warning on the tab', () {
      final Uri url = Uri.parse('https://bad.example/');
      host.certificateRefused('t0', url, 'expired');
      expect(tabs.value.suggestionOf('t0'), CertificateProblem(url, 'expired'));
    });

    test('the next page in the tab clears the warning', () {
      host.certificateRefused('t0', Uri.parse('https://bad.example/'), 'x');
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://good.example/')));
      expect(tabs.value.suggestionOf('t0'), isNull);
    });
  });

  group('full screen', () {
    test('enter and exit follow the page', () async {
      host.fullscreenChanged('t0', isFullscreen: true);
      host.fullscreenChanged('t0', isFullscreen: false);
      await Future<void>.delayed(Duration.zero);
      expect(fullscreen.calls, <String>['enter', 'exit']);
    });

    test('showing another tab gives the bars back', () async {
      host.fullscreenChanged('t0', isFullscreen: true);
      await Future<void>.delayed(Duration.zero);
      tabs.openTab();
      await Future<void>.delayed(Duration.zero);
      expect(fullscreen.calls, <String>['enter', 'exit']);
    });

    test('closing the tab gives the bars back', () async {
      tabs.openTab();
      final String second = tabs.value.activeTab.id;
      host.fullscreenChanged(second, isFullscreen: true);
      await Future<void>.delayed(Duration.zero);
      tabs.closeTab(second);
      await Future<void>.delayed(Duration.zero);
      expect(fullscreen.calls, <String>['enter', 'exit']);
    });

    test('releaseFullscreen does nothing when not full screen', () async {
      await host.releaseFullscreen();
      expect(fullscreen.calls, isEmpty);
    });
  });

  group('a lost renderer', () {
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('the view is rebuilt from the last saved state', () async {
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://example.com/')));
      final Uint8List saved = Uint8List.fromList(<int>[1, 2, 3]);
      await WebViewStateStore(files).put('t0', saved);
      engine.live.add('t0');
      host.rendererLost('t0', didCrash: true);
      await settle();
      await settle();
      expect(tabs.generationOf('t0'), 1);
      expect(tabs.configFor(tabs.value.tabs.single).restoredState, saved);
      expect(engine.calls, contains('dispose t0'));
      expect(presenter.recovered, 1);
    });

    test('without saved state it loads the address again', () async {
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://example.com/a')));
      host.rendererLost('t0', didCrash: false);
      await settle();
      await settle();
      final TabViewConfig config = tabs.configFor(tabs.value.tabs.single);
      expect(config.restoredState, isNull);
      expect(config.initialUrl, Uri.parse('https://example.com/a'));
    });

    test('a private tab keeps nothing and reloads its address', () async {
      tabs.closeTab('t0');
      final String priv = tabs.openTab(
        url: Uri.parse('https://example.com/p'),
        isIncognito: true,
      )!;
      await WebViewStateStore(files).put(priv, Uint8List.fromList(<int>[9]));
      host.rendererLost(priv, didCrash: true);
      await settle();
      await settle();
      expect(tabs.configFor(tabs.value.activeTab).restoredState, isNull);
      expect(tabs.generationOf(priv), 1);
    });

    test('a tab that is gone is ignored', () async {
      host.rendererLost('nope', didCrash: true);
      await settle();
      expect(presenter.recovered, 0);
    });
  });
}
