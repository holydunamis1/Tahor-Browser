import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/widgets/browser/https_interstitial.dart';
import 'package:tahorbrowser/widgets/browser/open_in_system_browser_banner.dart';
import 'package:tahorbrowser/widgets/browser/view_mode_toggle.dart';
import 'package:tahorbrowser/core/theme/dark_theme.dart';
import 'package:tahorbrowser/core/theme/light_theme.dart';

import 'support/golden_helpers.dart';

/// The B18 widgets that draw themselves (the dialogs and sheets are shown
/// through routes and are covered by behaviour and semantics tests).
Widget sheet() {
  return SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 8),
        OpenInSystemBrowserBanner(
          host: 'accounts.example.com',
          onOpen: () {},
          onDismiss: () {},
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            ViewModeToggle(desktop: false, onChanged: (bool _) {}),
            ViewModeToggle(desktop: true, onChanged: (bool _) {}),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 440,
          child: HttpsInterstitial(
            kind: InterstitialKind.httpsUnavailable,
            host: 'example.com',
            onGoBack: () {},
            onContinue: () {},
          ),
        ),
        SizedBox(
          height: 440,
          child: HttpsInterstitial(
            kind: InterstitialKind.certificate,
            host: 'example.com',
            detail: 'The certificate expired on 1 January.',
            onGoBack: () {},
            onContinue: () {},
          ),
        ),
      ],
    ),
  );
}

void main() {
  for (final GoldenVariant v in GoldenVariant.values) {
    testWidgets('B18 widgets, ${v.name}', (WidgetTester tester) async {
      await pumpGolden(
        tester,
        sheet(),
        theme: v == GoldenVariant.dark ? darkTheme : lightTheme,
        direction: v.direction,
        textScale: v.textScale,
      );
      await expectLater(
        find.byKey(goldenBoundary),
        matchesGoldenFile('goldens/b18_${v.name}.png'),
      );
    });
  }
}
