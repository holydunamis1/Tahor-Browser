import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/widgets/browser/https_interstitial.dart';
import 'package:tahorbrowser/widgets/browser/image_long_press_menu.dart';
import 'package:tahorbrowser/widgets/browser/js_alert_dialog.dart';
import 'package:tahorbrowser/widgets/browser/open_in_system_browser_banner.dart';
import 'package:tahorbrowser/widgets/browser/site_settings_sheet.dart';
import 'package:tahorbrowser/widgets/browser/view_mode_toggle.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';
import 'package:tahorbrowser/widgets/core/premium_toggle.dart';

import 'support/test_host.dart';

void main() {
  final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();

  Future<BuildContext> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      routeHost(nav, (BuildContext c) => const SizedBox.expand()),
    );
    return tester.element(find.byType(SizedBox).first);
  }

  group('JavaScript dialogs', () {
    testWidgets('an alert names the page and has one button', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.alert,
        host: 'example.com',
        message: 'Hello',
      );
      await tester.pumpAndSettle();
      expect(find.text('example.com says'), findsOneWidget);
      expect(find.text('Hello'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect((await result).accepted, isTrue);
    });

    testWidgets('a confirm can be cancelled', (WidgetTester tester) async {
      final BuildContext context = await mount(tester);
      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.confirm,
        host: 'example.com',
        message: 'Sure?',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await result).accepted, isFalse);
    });

    testWidgets('a dismissed dialog counts as cancelled', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.confirm,
        host: 'example.com',
        message: 'Sure?',
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect((await result).accepted, isFalse);
    });

    testWidgets('a prompt starts with the default and returns what was typed', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.prompt,
        host: 'example.com',
        message: 'Your name?',
        defaultValue: 'Ada',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Ada',
      );
      await tester.enterText(find.byType(EditableText), 'Grace');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final JsDialogResult r = await result;
      expect(r.accepted, isTrue);
      expect(r.text, 'Grace');
    });

    testWidgets('a cancelled prompt returns no text', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.prompt,
        host: 'example.com',
        message: 'Your name?',
        defaultValue: 'Ada',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final JsDialogResult r = await result;
      expect(r.accepted, isFalse);
      expect(r.text, isNull);
    });

    testWidgets('the prevent switch appears only when offered', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      unawaited(
        showJsDialog(
          context: context,
          kind: JsDialogKind.alert,
          host: 'example.com',
          message: 'One',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PremiumToggle), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final Future<JsDialogResult> result = showJsDialog(
        context: context,
        kind: JsDialogKind.alert,
        host: 'example.com',
        message: 'Three',
        offerPrevent: true,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Prevent this page from showing more dialogs'),
        findsOneWidget,
      );
      await tester.tap(
        find.text('Prevent this page from showing more dialogs'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect((await result).prevent, isTrue);
    });

    testWidgets('a very long message scrolls and keeps the buttons', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      unawaited(
        showJsDialog(
          context: context,
          kind: JsDialogKind.alert,
          host: 'example.com',
          message: List<String>.filled(200, 'line').join('\n'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('OK'), findsOneWidget);
    });
  });

  group('permission prompt', () {
    testWidgets('names the site and the thing asked for', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      unawaited(
        showPermissionPrompt(
          context: context,
          host: 'example.com',
          kind: SitePermissionKind.camera,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('example.com wants to use your camera'), findsOneWidget);
    });

    testWidgets('allow is remembered unless the switch is turned off', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      Future<PermissionDecision?> ask() => showPermissionPrompt(
        context: context,
        host: 'example.com',
        kind: SitePermissionKind.microphone,
      );

      Future<PermissionDecision?> result = ask();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();
      PermissionDecision? d = await result;
      expect(d!.allow, isTrue);
      expect(d.remember, isTrue);

      result = ask();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remember for this site'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Don\'t allow'));
      await tester.pumpAndSettle();
      d = await result;
      expect(d!.allow, isFalse);
      expect(d.remember, isFalse);
    });

    testWidgets('dismissing gives no decision', (WidgetTester tester) async {
      final BuildContext context = await mount(tester);
      final Future<PermissionDecision?> result = showPermissionPrompt(
        context: context,
        host: 'example.com',
        kind: SitePermissionKind.location,
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(await result, isNull);
    });
  });

  group('HttpsInterstitial', () {
    Widget page({
      required InterstitialKind kind,
      required VoidCallback onBack,
      required VoidCallback onContinue,
      String? detail,
    }) => testHost(
      HttpsInterstitial(
        kind: kind,
        host: 'example.com',
        detail: detail,
        onGoBack: onBack,
        onContinue: onContinue,
      ),
    );

    testWidgets('a missing secure version offers Go back and, plainly, HTTP', (
      WidgetTester tester,
    ) async {
      int back = 0;
      int go = 0;
      await tester.pumpWidget(
        page(
          kind: InterstitialKind.httpsUnavailable,
          onBack: () => back++,
          onContinue: () => go++,
        ),
      );
      expect(find.text('Can\'t connect securely'), findsOneWidget);
      expect(find.textContaining('example.com'), findsOneWidget);
      await tester.tap(find.text('Go back'));
      await tester.tap(find.text('Continue over HTTP'));
      expect(back, 1);
      expect(go, 1);
    });

    testWidgets('a certificate error hides going on behind the details', (
      WidgetTester tester,
    ) async {
      int go = 0;
      await tester.pumpWidget(
        page(
          kind: InterstitialKind.certificate,
          detail: 'Certificate expired',
          onBack: () {},
          onContinue: () => go++,
        ),
      );
      expect(find.text('Your connection isn\'t private'), findsOneWidget);
      expect(find.text('Continue anyway (unsafe)'), findsNothing);
      expect(find.text('Certificate expired'), findsNothing);

      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(find.text('Certificate expired'), findsOneWidget);
      expect(go, 0);
      await tester.tap(find.text('Continue anyway (unsafe)'));
      expect(go, 1);
    });

    testWidgets('the details close again', (WidgetTester tester) async {
      await tester.pumpWidget(
        page(
          kind: InterstitialKind.certificate,
          onBack: () {},
          onContinue: () {},
        ),
      );
      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(find.text('Continue anyway (unsafe)'), findsOneWidget);
      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(find.text('Continue anyway (unsafe)'), findsNothing);
    });

    testWidgets('fits a small screen without overflow', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        testHost(
          HttpsInterstitial(
            kind: InterstitialKind.certificate,
            host: 'a-very-long-host-name.example.com',
            detail: List<String>.filled(30, 'detail').join(' '),
            onGoBack: () {},
            onContinue: () {},
          ),
          media: const MediaQueryData(size: Size(300, 400)),
        ),
      );
      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('OpenInSystemBrowserBanner', () {
    testWidgets('names the host and reports Open and dismiss', (
      WidgetTester tester,
    ) async {
      int open = 0;
      int dismiss = 0;
      await tester.pumpWidget(
        testHost(
          OpenInSystemBrowserBanner(
            host: 'accounts.example.com',
            onOpen: () => open++,
            onDismiss: () => dismiss++,
          ),
        ),
      );
      expect(
        find.text(
          'accounts.example.com may work better in your system browser.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Open'));
      await tester.tap(
        find.byWidgetPredicate(
          (Widget w) => w is IconChip && w.semanticLabel == 'Dismiss',
        ),
      );
      expect(open, 1);
      expect(dismiss, 1);
    });
  });

  group('image menu', () {
    testWidgets('has its five rows, and each runs its action and closes', (
      WidgetTester tester,
    ) async {
      final BuildContext context = await mount(tester);
      final List<String> seen = <String>[];
      Future<void> open() => showLongPressMenu(
        context: context,
        imageUrl: 'https://img.example.com/a.png',
        onOpen: (_) => seen.add('open'),
        onOpenInPrivateTab: (_) => seen.add('private'),
        onOpenInNewTab: (_) => seen.add('tab'),
        onCopyLink: (_) => seen.add('copy'),
        onShare: (_) => seen.add('share'),
        onSaveImage: (_) => seen.add('save'),
      );

      for (final (String label, String id) in <(String, String)>[
        ('Open image', 'open'),
        ('Open in new tab', 'tab'),
        ('Copy image link', 'copy'),
        ('Share', 'share'),
        ('Save image', 'save'),
      ]) {
        unawaited(open());
        await tester.pumpAndSettle();
        expect(find.text('img.example.com'), findsOneWidget);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(seen.last, id);
        expect(find.text(label), findsNothing);
      }
      expect(seen, <String>['open', 'tab', 'copy', 'share', 'save']);
    });
  });

  group('ViewModeToggle', () {
    testWidgets('shows the state and reports a change', (
      WidgetTester tester,
    ) async {
      bool? changed;
      await tester.pumpWidget(
        testHost(
          ViewModeToggle(desktop: false, onChanged: (bool v) => changed = v),
        ),
      );
      expect(
        tester.widget<PremiumToggle>(find.byType(PremiumToggle)).value,
        isFalse,
      );
      await tester.tap(find.byType(PremiumToggle));
      expect(changed, isTrue);
    });
  });

  group('semantics', () {
    testWidgets('the toggle announces which version is on', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(
        testHost(ViewModeToggle(desktop: true, onChanged: (bool _) {})),
      );
      expect(find.bySemanticsLabel('Desktop site'), findsOneWidget);
      await tester.pumpWidget(
        testHost(ViewModeToggle(desktop: false, onChanged: (bool _) {})),
      );
      expect(find.bySemanticsLabel('Mobile site'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the warning page title is a header', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(
        testHost(
          HttpsInterstitial(
            kind: InterstitialKind.certificate,
            host: 'example.com',
            onGoBack: () {},
            onContinue: () {},
          ),
        ),
      );
      expect(
        tester.getSemantics(find.text('Your connection isn\'t private')),
        isSemantics(isHeader: true),
      );
      handle.dispose();
    });

    testWidgets('the banner buttons have names', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(
        testHost(
          OpenInSystemBrowserBanner(
            host: 'example.com',
            onOpen: () {},
            onDismiss: () {},
          ),
        ),
      );
      expect(find.bySemanticsLabel('Dismiss'), findsOneWidget);
      expect(find.bySemanticsLabel('Open'), findsOneWidget);
      handle.dispose();
    });
  });
}
