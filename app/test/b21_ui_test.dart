import 'dart:async';
import 'dart:ui' show GestureSettings, PointerDeviceKind;
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/constants/route_names.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/screens/about_screen.dart';
import 'package:tahorbrowser/screens/browser_screen.dart';
import 'package:tahorbrowser/screens/pdf_screen.dart';
import 'package:tahorbrowser/screens/site_settings_screen.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';
import 'package:tahorbrowser/widgets/core/error_state.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  Finder chip(String label) => find.byWidgetPredicate(
    (Widget w) => w is IconChip && w.semanticLabel == label,
  );

  Future<void> open(
    WidgetTester tester,
    String route, {
    Object? arguments,
  }) async {
    final NavigatorState navigator = Navigator.of(
      tester.element(find.byType(BrowserScreen)),
    );
    unawaited(navigator.pushNamed<void>(route, arguments: arguments));
    await tester.pumpAndSettle();
  }

  group('site settings', () {
    appTest('says so when no site has settings of its own', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(tester);
      await open(tester, RouteNames.siteSettings);
      expect(find.byType(SiteSettingsScreen), findsOneWidget);
      expect(find.text('No site settings yet'), findsOneWidget);
      expect(find.text('Clear all'), findsNothing);
    });

    appTest('lists each site with what differs, and removes one', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      await app.deps.siteSettings.update(
        'example.com',
        (SiteSetting s) => s
            .copyWith(jsEnabled: false, desktopMode: true)
            .withPermission(SitePermissionKind.camera, SitePermission.deny),
      );
      await app.deps.siteSettings.update(
        'other.org',
        (SiteSetting s) => s.copyWith(adblockEnabled: false),
      );
      await open(tester, RouteNames.siteSettings);
      expect(find.text('example.com'), findsOneWidget);
      expect(
        find.text('JavaScript off, Desktop site, Camera blocked'),
        findsOneWidget,
      );
      expect(find.text('other.org'), findsOneWidget);
      expect(find.text('Ad blocking off'), findsOneWidget);

      await tester.tap(chip('Remove').first);
      await tester.pumpAndSettle();
      expect(find.text('example.com'), findsNothing);
      expect(find.text('other.org'), findsOneWidget);
      expect(app.deps.siteSettings.forHost('example.com').isDefault, isTrue);
      expect(find.text('example.com is back to the defaults'), findsOneWidget);
    });

    appTest('Clear all asks first, and Cancel keeps everything', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      await app.deps.siteSettings.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      await open(tester, RouteNames.siteSettings);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(find.text('Clear all site settings?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('example.com'), findsOneWidget);
    });

    appTest('confirming clears every site', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      await app.deps.siteSettings.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      await app.deps.siteSettings.update(
        'other.org',
        (SiteSetting s) => s.copyWith(adblockEnabled: false),
      );
      await open(tester, RouteNames.siteSettings);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear all').last);
      await tester.pumpAndSettle();
      expect(app.deps.siteSettings.overrides, isEmpty);
      expect(find.text('No site settings yet'), findsOneWidget);
    });

    appTest('tapping a site opens its settings', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      await app.deps.siteSettings.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      await open(tester, RouteNames.siteSettings);
      await tester.tap(find.text('example.com'));
      await tester.pumpAndSettle();
      expect(find.text('PERMISSIONS'), findsOneWidget);
    });
  });

  group('the menu and Settings reach them', () {
    appTest('a page\'s menu has Site settings, which opens the sheet', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.handleEvent(
        PageStarted(tab, Uri.parse('https://example.com/')),
      );
      await tester.pumpAndSettle();
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Site settings'));
      await tester.pumpAndSettle();
      expect(find.text('PERMISSIONS'), findsOneWidget);
    });

    Future<void> openPageMenu(WidgetTester tester, Size pixels) async {
      tester.view.physicalSize = pixels;
      tester.view.devicePixelRatio = 2.625;
      // A status bar and a three-button navigation bar.
      tester.view.padding = const FakeViewPadding(top: 63, bottom: 132);
      addTearDown(tester.view.reset);
      final TestApp app = await TestApp.pump(tester);
      app.deps.tabs.handleEvent(
        PageStarted(
          app.deps.tabs.value.activeTab.id,
          Uri.parse('https://example.com/'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
    }

    appTest('Downloads and Settings are on screen without scrolling', (
      WidgetTester tester,
    ) async {
      await openPageMenu(tester, const Size(1080, 2340));
      expect(find.text('Downloads').hitTestable(), findsOneWidget);
      expect(find.text('Settings').hitTestable(), findsOneWidget);
    });

    appTest('the menu scrolls with the emulator\'s own screen and touch', (
      WidgetTester tester,
    ) async {
      // 8 logical pixels of touch slop, as Android reports.
      tester.view.gestureSettings = const GestureSettings(
        physicalTouchSlop: 21,
      );
      await openPageMenu(tester, const Size(720, 1100));
      final double before = tester.getTopLeft(find.text('Copy link')).dy;
      await tester.timedDrag(
        find.text('Site settings'),
        const Offset(0, -200),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Copy link')).dy, lessThan(before));
    });

    appTest('a swipe from a pointer of unknown kind scrolls the menu too', (
      WidgetTester tester,
    ) async {
      await openPageMenu(tester, const Size(720, 1100));
      final double before = tester.getTopLeft(find.text('Copy link')).dy;
      final TestGesture swipe = await tester.startGesture(
        tester.getCenter(find.text('Site settings')),
        kind: PointerDeviceKind.unknown,
      );
      for (int i = 0; i < 20; i++) {
        await swipe.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await swipe.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Copy link')).dy, lessThan(before));
    });

    appTest('on a short screen a finger swipe scrolls the menu', (
      WidgetTester tester,
    ) async {
      await openPageMenu(tester, const Size(1080, 1500));
      // Many small moves, as a finger makes, not one jump.
      await tester.timedDrag(
        find.text('Desktop site'),
        const Offset(0, -250),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      await tester.timedDrag(
        find.text('Downloads'),
        const Offset(0, -250),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(find.text('Settings').hitTestable(), findsOneWidget);
    });

    appTest('Settings lists Site settings and About', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(tester);
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Site settings'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('About'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('About'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutScreen), findsOneWidget);
    });
  });

  group('About', () {
    appTest('shows the version and the limits, honestly', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(tester);
      await open(tester, RouteNames.about);
      expect(find.text('Version 0.1.0 (1)'), findsOneWidget);
      expect(find.text('What to expect'), findsOneWidget);
      expect(find.textContaining('sign-in pages'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    appTest('Contact support writes to the support address', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      await open(tester, RouteNames.about);
      await tester.tap(find.text('Contact support'));
      await tester.pumpAndSettle();
      final Uri mail = app.launcher.apps.single;
      expect(mail.scheme, 'mailto');
      expect(mail.path, AppConstants.supportEmail);
      expect(mail.query, 'subject=Tahor%20Browser%200.1.0');
    });

    appTest('the licences screen names the ad-blocking list\'s authors', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(tester);
      await open(tester, RouteNames.licences);
      expect(find.byType(LicencesScreen), findsOneWidget);
      expect(find.text('Ad-blocking list'), findsOneWidget);
      expect(find.textContaining('The EasyList authors'), findsOneWidget);
      expect(find.textContaining('CC BY-SA 3.0'), findsOneWidget);
    });

    appTest('and then every package\'s licence text', (
      WidgetTester tester,
    ) async {
      await TestApp.pump(tester);
      final NavigatorState navigator = Navigator.of(
        tester.element(find.byType(BrowserScreen)),
      );
      unawaited(
        navigator.push<void>(
          PageRouteBuilder<void>(
            pageBuilder: (BuildContext context, _, _) => LicencesScreen(
              loader: () async => const <LicenceEntry>[
                LicenceEntry(<String>['alpha', 'beta'], <String>['Terms one']),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('alpha, beta'), findsOneWidget);
      expect(find.text('Terms one'), findsOneWidget);
    });
  });

  group('the PDF viewer', () {
    final Uri url = Uri.parse('https://example.com/files/doc.pdf');
    final Uint8List pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n'));

    FakePdfSession session(int pages) => FakePdfSession(
      List<({double width, double height})>.filled(pages, (
        width: 100,
        height: 140,
      )),
    );

    appTest('shows the page indicator and asks for the first page', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final FakePdfSession s = session(3);
      (app.deps.pdfRenderer as FakePdfRenderer).session = s;
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      await tester.pumpAndSettle();
      expect(find.byType(PdfScreen), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);
      expect(find.text('example.com'), findsOneWidget);
      expect(s.rendered, contains(0));
    });

    appTest('Back leaves and gives the document back', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final FakePdfSession s = session(1);
      (app.deps.pdfRenderer as FakePdfRenderer).session = s;
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      await tester.tap(chip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfScreen), findsNothing);
      expect(s.disposed, isTrue);
    });

    appTest('Share and Open in system browser use the address', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      (app.deps.pdfRenderer as FakePdfRenderer).session = session(1);
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      await tester.tap(chip('Open in system browser'));
      await tester.pumpAndSettle();
      expect(app.launcher.systemBrowser, <Uri>[url]);
      await tester.tap(chip('Share'));
      await tester.pumpAndSettle();
      expect(app.share.shared.single.$1, url);
    });

    appTest('a server error offers the system browser', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      app.http.answer(url.toString(), <int>[], status: 404);
      await open(tester, RouteNames.pdf, arguments: url);
      expect(find.text('The server answered with error 404.'), findsOneWidget);
      await tester.tap(find.text('Open in system browser').last);
      await tester.pumpAndSettle();
      expect(app.launcher.systemBrowser, <Uri>[url]);
    });

    appTest('an HTML answer is not a PDF', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      app.http.answer(url.toString(), utf8.encode('<html></html>'));
      await open(tester, RouteNames.pdf, arguments: url);
      expect(find.text('This address did not return a PDF.'), findsOneWidget);
    });

    appTest('a damaged file says so', (WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      expect(find.textContaining('could not be opened'), findsOneWidget);
    });

    appTest('a network failure has Try again, which fetches again', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      app.http.failWith = const NetworkError.offline();
      await open(tester, RouteNames.pdf, arguments: url);
      expect(find.byType(ErrorState), findsOneWidget);
      (app.deps.pdfRenderer as FakePdfRenderer).session = session(2);
      app.http
        ..failWith = null
        ..answer(url.toString(), pdf);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 2'), findsOneWidget);
    });

    appTest('a protected file asks for the password and keeps asking', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final FakePdfRenderer renderer = app.deps.pdfRenderer as FakePdfRenderer;
      renderer.passwordRequired = 'secret';
      renderer.session = session(1);
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      expect(find.text('This PDF is protected'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'nope');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('That password did not work.'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'secret');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 1'), findsOneWidget);
      expect(renderer.passwords, <String?>[null, 'nope', 'secret']);
    });

    appTest('closing the password prompt leaves the viewer', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final FakePdfRenderer renderer = app.deps.pdfRenderer as FakePdfRenderer;
      renderer.passwordRequired = 'secret';
      app.http.answer(url.toString(), pdf);
      await open(tester, RouteNames.pdf, arguments: url);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfScreen), findsNothing);
    });
  });

  group('a PDF link in a tab', () {
    appTest('opens the viewer instead of loading the page', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      (app.deps.pdfRenderer as FakePdfRenderer).session = FakePdfSession(
        const <({double width, double height})>[(width: 100, height: 140)],
      );
      final Uri url = Uri.parse('https://example.com/a.pdf');
      app.http.answer(url.toString(), utf8.encode('%PDF-1.7'));
      final String tab = app.deps.tabs.value.activeTab.id;
      app.deps.engineHost.openPdf(tab, url);
      await tester.pumpAndSettle();
      expect(find.byType(PdfScreen), findsOneWidget);
      expect(find.text('1 of 1'), findsOneWidget);
    });

    appTest('a tab nobody is looking at opens nothing', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final String first = app.deps.tabs.value.activeTab.id;
      app.deps.tabs.openTab();
      await tester.pumpAndSettle();
      app.deps.engineHost.openPdf(first, Uri.parse('https://a.com/a.pdf'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfScreen), findsNothing);
    });
  });
}
