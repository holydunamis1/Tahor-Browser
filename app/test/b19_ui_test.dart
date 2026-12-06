import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/widgets/browser/https_interstitial.dart';
import 'package:tahorbrowser/widgets/browser/open_in_system_browser_banner.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';

import 'support/test_app.dart';

void main() {
  Finder chip(String label) => find.byWidgetPredicate(
    (Widget w) => w is IconChip && w.semanticLabel == label,
  );

  final Uri google = Uri.parse(
    'https://accounts.google.com/o/oauth2/v2/auth?client_id=x',
  );

  group('HTTPS-only mode in Settings', () {
    appTest('is on, and the switch turns it off and on', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      expect(app.deps.settings.value.httpsOnly, isTrue);
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('HTTPS-only mode'), findsOneWidget);
      await tester.tap(find.text('HTTPS-only mode'));
      await tester.pumpAndSettle();
      expect(app.deps.settings.value.httpsOnly, isFalse);
      await tester.tap(find.text('HTTPS-only mode'));
      await tester.pumpAndSettle();
      expect(app.deps.settings.value.httpsOnly, isTrue);
    });

    appTest('the setting is what the policy follows', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      NavigationDecision decide() => app.deps.urlPolicy.decide(
        NavigationRequest(
          tabId: app.deps.tabs.value.activeTab.id,
          uri: Uri.parse('http://example.com/'),
          isMainFrame: true,
          hasGesture: true,
        ),
      );
      expect(decide(), isA<RedirectNavigation>());
      await app.deps.settings.setHttpsOnly(false);
      app.deps.urlPolicy.takePendingUpgrade(app.deps.tabs.value.activeTab.id);
      expect(decide(), isA<AllowNavigation>());
    });
  });

  group('the system browser offer', () {
    appTest('shows the banner for Google\'s sign-in and opens the page', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.handleEvent(PageStarted(tab, google));
      await tester.pumpAndSettle();

      expect(find.byType(OpenInSystemBrowserBanner), findsOneWidget);
      expect(
        find.text(
          'accounts.google.com may work better in your system browser.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(app.launcher.systemBrowser, contains(google));
      expect(find.byType(OpenInSystemBrowserBanner), findsNothing);
    });

    appTest('can be dismissed, and does not come back for the site', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.handleEvent(PageStarted(tab, google));
      await tester.pumpAndSettle();
      await tester.tap(chip('Dismiss'));
      await tester.pumpAndSettle();
      expect(find.byType(OpenInSystemBrowserBanner), findsNothing);

      app.deps.tabs.handleEvent(PageStarted(tab, google));
      await tester.pumpAndSettle();
      expect(find.byType(OpenInSystemBrowserBanner), findsNothing);
    });

    appTest('is not shown for an ordinary page', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.handleEvent(
        PageStarted(tab, Uri.parse('https://example.com/')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OpenInSystemBrowserBanner), findsNothing);
    });
  });

  group('the secure version would not load', () {
    Future<(TestApp, String)> failedUpgrade(WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.urlPolicy.decide(
        NavigationRequest(
          tabId: tab,
          uri: Uri.parse('http://example.com/page'),
          isMainFrame: true,
          hasGesture: true,
        ),
      );
      app.deps.tabs.handleEvent(
        PageStarted(tab, Uri.parse('https://example.com/page')),
      );
      app.deps.tabs.handleEvent(
        ErrorOccurred(tab, const NetworkError.timeout()),
      );
      await tester.pumpAndSettle();
      return (app, tab);
    }

    appTest('shows the warning page instead of the error page', (
      WidgetTester tester,
    ) async {
      await failedUpgrade(tester);
      expect(find.byType(HttpsInterstitial), findsOneWidget);
      expect(find.text('Can\'t connect securely'), findsOneWidget);
      expect(find.text('Continue over HTTP'), findsOneWidget);
    });

    appTest('Continue over HTTP allows the site and loads it', (
      WidgetTester tester,
    ) async {
      final (TestApp app, String tab) = await failedUpgrade(tester);
      await tester.tap(find.text('Continue over HTTP'));
      await tester.pumpAndSettle();

      expect(app.deps.urlPolicy.httpAllowed('example.com'), isTrue);
      expect(app.deps.tabs.value.suggestionOf(tab), isNull);
      expect(find.byType(HttpsInterstitial), findsNothing);
      expect(app.engine.calls, contains('load $tab http://example.com/page'));
    });

    appTest('Go back clears the warning without allowing http', (
      WidgetTester tester,
    ) async {
      final (TestApp app, String tab) = await failedUpgrade(tester);
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(app.deps.tabs.value.suggestionOf(tab), isNull);
      expect(app.deps.urlPolicy.httpAllowed('example.com'), isFalse);
    });
  });
}
