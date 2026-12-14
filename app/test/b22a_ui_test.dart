import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/default_browser.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  Finder chip(String label) => find.byWidgetPredicate(
    (Widget w) => w is IconChip && w.semanticLabel == label,
  );

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(chip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
  }

  group('the Default browser row in Settings', () {
    appTest('asks the system when tapped', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      await openSettings(tester);
      expect(find.text('Default browser'), findsOneWidget);
      await tester.tap(find.text('Default browser'));
      await tester.pumpAndSettle();
      expect(app.choice.requests, 1);
      expect(find.text('Tahor is already your default browser'), findsNothing);
    });

    appTest('says so when Tahor already is the default', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(
        tester,
        defaultBrowser: FakeDefaultBrowser(
          outcome: DefaultBrowserOutcome.alreadyDefault,
        ),
      );
      await openSettings(tester);
      await tester.tap(find.text('Default browser'));
      await tester.pump();
      expect(app.choice.requests, 1);
      expect(
        find.text('Tahor is already your default browser'),
        findsOneWidget,
      );
    });

    appTest('says so when the system screen could not be opened', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(
        tester,
        defaultBrowser: FakeDefaultBrowser(
          outcome: DefaultBrowserOutcome.failed,
        ),
      );
      await openSettings(tester);
      await tester.tap(find.text('Default browser'));
      await tester.pump();
      expect(
        find.text('Could not open the default browser settings'),
        findsOneWidget,
      );
    });

    appTest('is not shown where the platform does not offer it', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(
        tester,
        defaultBrowser: FakeDefaultBrowser(isSupported: false),
      );
      await openSettings(tester);
      expect(find.text('On start-up'), findsOneWidget);
      expect(find.text('Default browser'), findsNothing);
    });
  });

  group('a link from another app', () {
    appTest('opens in a tab and leaves Settings for the page', (
      WidgetTester tester,
    ) async {
      // A tall screen: the menu of a page with a page loaded is long.
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final TestApp app = await TestApp.pump(tester);
      app.deps.tabs.handleEvent(
        PageStarted(
          app.deps.tabs.activeTab.id,
          Uri.parse('https://a.example/'),
        ),
      );
      await tester.pumpAndSettle();
      await openSettings(tester);
      expect(find.text('Settings'), findsWidgets);

      app.links.send(Uri.parse('https://example.com/from-another-app'));
      await tester.pumpAndSettle();

      expect(app.deps.tabs.value.tabs, hasLength(2));
      expect(
        app.deps.tabs.activeTab.url,
        'https://example.com/from-another-app',
      );
      expect(find.text('On start-up'), findsNothing);
      expect(chip('Menu'), findsOneWidget);
    });

    appTest('the link the app was started with opens as the app starts', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(
        tester,
        links: FakeIncomingLinks(initial: Uri.parse('https://cold.example/')),
      );
      expect(app.deps.tabs.activeTab.url, 'https://cold.example/');
      expect(app.deps.tabs.value.tabs, hasLength(1));
    });
  });
}
