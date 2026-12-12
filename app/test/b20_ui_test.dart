import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/contracts/permissions.dart';
import 'package:tahorbrowser/core/models/js_dialog.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/widgets/browser/https_interstitial.dart';
import 'package:tahorbrowser/widgets/browser/new_tab_page.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  final Uri bad = Uri.parse('https://bad.example/');

  JsDialogRequest dialog(String tab, JsDialogKind kind) => JsDialogRequest(
    tabId: tab,
    kind: kind,
    url: Uri.parse('https://example.com/p'),
    message: 'Are you sure?',
    defaultValue: 'x',
  );

  group('a page\'s dialogs on the real screen', () {
    appTest('a confirm shows the host and carries the answer back', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      final Future<JsDialogResult> answer = app.deps.engineHost.showJsDialog(
        dialog(tab, JsDialogKind.confirm),
      );
      await tester.pumpAndSettle();
      expect(find.text('example.com says'), findsOneWidget);
      expect(find.text('Are you sure?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect((await answer).accepted, isTrue);
    });

    appTest('cancelling a confirm is a no', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      final Future<JsDialogResult> answer = app.deps.engineHost.showJsDialog(
        dialog(tab, JsDialogKind.confirm),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await answer).accepted, isFalse);
    });

    appTest('the third dialog offers to prevent more, and it holds', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      for (int i = 0; i < 2; i++) {
        final Future<JsDialogResult> a = app.deps.engineHost.showJsDialog(
          dialog(tab, JsDialogKind.alert),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Prevent this page from showing more dialogs'),
          findsNothing,
        );
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        await a;
      }
      final Future<JsDialogResult> third = app.deps.engineHost.showJsDialog(
        dialog(tab, JsDialogKind.alert),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Prevent this page from showing more dialogs'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await third;

      final Future<JsDialogResult> fourth = app.deps.engineHost.showJsDialog(
        dialog(tab, JsDialogKind.alert),
      );
      await tester.pumpAndSettle();
      expect(find.text('OK'), findsNothing);
      expect((await fourth).accepted, isFalse);
    });
  });

  group('permission prompts on the real screen', () {
    appTest('asks, grants after the system agrees, and keeps the answer', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final FakePermissions os = app.deps.permissions as FakePermissions;
      os.onRequest[SitePermissionKind.camera] = OsPermissionStatus.granted;
      final String tab = app.deps.tabs.value.activeTab.id;
      final Future<Set<SitePermissionKind>> got = app.deps.engineHost
          .requestPermissions(
            PermissionAsk(
              tabId: tab,
              origin: Uri.parse('https://example.com/'),
              kinds: const <SitePermissionKind>[SitePermissionKind.camera],
            ),
          );
      await tester.pumpAndSettle();
      expect(find.textContaining('example.com'), findsWidgets);
      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();
      expect(await got, <SitePermissionKind>{SitePermissionKind.camera});
      expect(
        app.deps.siteSettings.forHost('example.com').camera,
        SitePermission.allow,
      );
    });

    appTest('Don\'t allow refuses', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      final Future<Set<SitePermissionKind>> got = app.deps.engineHost
          .requestPermissions(
            PermissionAsk(
              tabId: tab,
              origin: Uri.parse('https://example.com/'),
              kinds: const <SitePermissionKind>[SitePermissionKind.location],
            ),
          );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Don\'t allow'));
      await tester.pumpAndSettle();
      expect(await got, isEmpty);
    });
  });

  group('the certificate warning page', () {
    appTest('shows for a refused certificate and Go back closes it', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.engineHost.certificateRefused(tab, bad, 'expired');
      await tester.pumpAndSettle();
      expect(find.byType(HttpsInterstitial), findsOneWidget);
      expect(find.text('Your connection isn\'t private'), findsOneWidget);
      expect(find.text('Continue anyway (unsafe)'), findsNothing);

      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(find.byType(HttpsInterstitial), findsNothing);
      expect(app.deps.engineHost.isCertificateAllowed(bad), isFalse);
    });

    appTest('Continue anyway allows the host and reloads', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.engineHost.certificateRefused(tab, bad, 'expired');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue anyway (unsafe)'));
      await tester.pumpAndSettle();
      expect(app.deps.engineHost.isCertificateAllowed(bad), isTrue);
      expect(find.byType(HttpsInterstitial), findsNothing);
      expect(app.engine.calls, contains('reload $tab'));
    });
  });

  group('windows and recovery on the real screen', () {
    appTest('a window gets a view, not the start page', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String opener = app.deps.tabs.value.activeTab.id;
      final bool ok = await app.deps.engineHost.openWindow(
        NewWindowRequest(
          openerTabId: opener,
          windowId: 7,
          url: null,
          hasGesture: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(ok, isTrue);
      expect(find.byType(NewTabPage), findsNothing);
      expect(
        app.engine.builtConfigs.where((TabViewConfig c) => c.windowId == 7),
        isNotEmpty,
      );
    });

    appTest('a window keeps its view when its first report is not a start', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String opener = app.deps.tabs.value.activeTab.id;
      await app.deps.engineHost.openWindow(
        NewWindowRequest(
          openerTabId: opener,
          windowId: 7,
          url: null,
          hasGesture: true,
        ),
      );
      final String window = app.deps.tabs.value.activeTab.id;
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey<String>('view-$window')), findsOneWidget);

      // Progress or a title can arrive before the page start. The tab is
      // still blank, but its view must not be thrown away for the start page.
      app.deps.tabs.handleEvent(ProgressChanged(window, 0.3));
      await tester.pumpAndSettle();
      expect(app.deps.tabs.hasPendingWindow(window), isFalse);
      expect(app.deps.tabs.value.activeTab.isBlank, isTrue);
      expect(find.byKey(ValueKey<String>('view-$window')), findsOneWidget);
      expect(find.byType(NewTabPage), findsNothing);

      // A tab the person opened themselves is still blank without a view.
      app.deps.tabs.closeTab(window);
      app.deps.tabs.openTab();
      await tester.pumpAndSettle();
      expect(find.byType(NewTabPage), findsOneWidget);
    });

    appTest('a lost renderer rebuilds the view and says so', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.handleEvent(
        PageStarted(tab, Uri.parse('https://example.com/')),
      );
      await tester.pumpAndSettle();
      final int before = app.engine.builtConfigs.length;
      app.deps.engineHost.rendererLost(tab, didCrash: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(app.engine.builtConfigs.length, greaterThan(before));
      expect(app.engine.calls, contains('dispose $tab'));
      expect(find.text('Page reloaded after a problem'), findsOneWidget);
    });
  });
}
