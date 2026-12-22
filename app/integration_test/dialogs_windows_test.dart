import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/models/js_dialog.dart';
import 'package:tahorbrowser/core/models/permission_decision.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/engine_host_service.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// Answers the web view's dialogs without a person, so the whole path from the
/// page to the engine to the host and back runs on a real web view.
class ScriptedPresenter implements HostPresenter {
  @override
  Future<bool> askDownload(DownloadPrompt prompt) async => true;

  @override
  void showDownloadProgress(String id) {}

  JsDialogResult? answer = const JsDialogResult(accepted: true);
  String promptText = 'Ada';
  final List<String> dialogs = <String>[];

  @override
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  }) async {
    dialogs.add('${kind.name}|$host|$message|$defaultValue');
    final JsDialogResult? a = answer;
    if (a == null) {
      return null;
    }
    return JsDialogResult(
      accepted: a.accepted,
      text: kind == JsDialogKind.prompt && a.accepted ? promptText : null,
    );
  }

  @override
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  }) async => null;

  final List<Uri> pdfs = <Uri>[];

  @override
  void showPdf(Uri url) => pdfs.add(url);

  final List<LongPressTarget> held = <LongPressTarget>[];

  @override
  void showPressMenu(LongPressTarget target) => held.add(target);

  @override
  void pageRecovered() {}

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

/// JavaScript dialogs, windows a page opens, certificate errors and a lost
/// renderer, on a real web view.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() => LiveApp.resetStorage(platform));

  testWidgets('alert, confirm and prompt are answered by the host', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final ScriptedPresenter presenter = ScriptedPresenter();
    app.deps.engineHost.attachPresenter(presenter);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/dialogs').toString());
      await pumpUntil(
        tester,
        () => tabs.activeTab.title == 'done true Ada',
        what: 'the page to receive the answers to its three dialogs',
      );
      expect(presenter.dialogs, <String>[
        'alert|127.0.0.1|hello|null',
        'confirm|127.0.0.1|sure?|null',
        'prompt|127.0.0.1|name?|def',
      ]);
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('dismissed dialogs answer no and nothing', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final ScriptedPresenter presenter = ScriptedPresenter()..answer = null;
    app.deps.engineHost.attachPresenter(presenter);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/dialogs').toString());
      await pumpUntil(
        tester,
        () => tabs.activeTab.title == 'done false null',
        what: 'the page to see its confirm cancelled and its prompt empty',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a tapped link to a new window opens it as a tab', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/opener').toString());
      await pumpUntil(
        tester,
        () =>
            tabs.activeTab.title == 'Opener' &&
            !tabs.value.activeRuntime.isLoading,
        what: 'the opener page to load',
      );
      final String openerId = tabs.activeTab.id;
      // The link fills the page, and only a tap counts as the person's.
      await tester.tapAt(tester.getCenter(find.byType(InAppWebView).first));
      await pumpUntil(
        tester,
        () => tabs.value.tabs.length == 2,
        what: 'a tab for the new window',
      );
      final String windowId = tabs.activeTab.id;
      expect(windowId, isNot(openerId));
      await pumpUntil(
        tester,
        () => tabs.activeTab.title == 'Page A',
        what: 'the new window to load its page',
      );
      expect(
        tabs.value.tabs.firstWhere((t) => t.id == openerId).title,
        'Opener',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a certificate error stops the page until the person goes on', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate('https://expired.badssl.com/');
      await pumpUntil(
        tester,
        () => tabs.value.suggestionOf(tabs.activeTab.id) is CertificateProblem,
        what: 'the certificate warning for an expired certificate',
      );
      expect(tabs.activeTab.title, isNot(contains('expired')));
      await app.deps.engineHost.continueDespiteCertificate(
        tabs.activeTab.id,
        'expired.badssl.com',
      );
      try {
        await pumpUntil(
          tester,
          () =>
              tabs.value.suggestionOf(tabs.activeTab.id) == null &&
              (tabs.activeTab.title ?? '').contains('expired.badssl.com'),
          what: 'the page to load after the exception',
        );
      } on TestFailure catch (e) {
        final TabsState state = tabs.value;
        final String id = tabs.activeTab.id;
        fail(
          '$e State: url=${tabs.activeTab.url} title=${tabs.activeTab.title} '
          'suggestion=${state.suggestionOf(id)} '
          'loading=${state.activeRuntime.isLoading} '
          'error=${state.activeRuntime.error}',
        );
      }
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a tab whose renderer was lost is rebuilt and loads again', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/b').toString());
      await pumpUntil(
        tester,
        () =>
            tabs.activeTab.title == 'Page B' &&
            !tabs.value.activeRuntime.isLoading,
        what: 'page B to load',
      );
      final String id = tabs.activeTab.id;
      final int before = server.requested.where((p) => p == '/b').length;
      app.deps.engineHost.rendererLost(id, didCrash: true);
      await pumpUntil(
        tester,
        () => tabs.generationOf(id) == 1,
        what: 'the view to be rebuilt',
      );
      await pumpUntil(
        tester,
        () => server.requested.where((p) => p == '/b').length > before,
        what: 'the rebuilt view to load the page again',
      );
      await pumpUntil(
        tester,
        () =>
            tabs.activeTab.title == 'Page B' &&
            !tabs.value.activeRuntime.isLoading,
        what: 'page B to show again',
      );
    } finally {
      await app.shutDown(tester);
    }
  });
}
