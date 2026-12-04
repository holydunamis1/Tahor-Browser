import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/icon_wrapper.dart';
import '../icons/semantic_icons.dart';

/// What a tab with no page shows: the name once and a line about the browser.
/// The address bar above is the only place to type, so the page has no second
/// search field. Bookmark shortcuts, a scan shortcut and the banner slot
/// arrive with their batches, below the name.
class NewTabPage extends StatelessWidget {
  const NewTabPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final l10n = context.l10n;
    // A little above the middle, where the eye lands on a tall empty page.
    return Align(
      alignment: const Alignment(0, -0.35),
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: AppInsets.symmetric(horizontal: Spacing.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: SizedBox.square(
                    dimension: 72,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.palette.accentDim,
                        borderRadius: theme.radii.heroRadius,
                      ),
                      child: Center(
                        child: AppIcon(
                          AppIcons.shieldCheck,
                          role: AppIconRole.hero,
                          size: 36,
                          color: theme.palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Spacing.m),
                Semantics(
                  header: true,
                  child: Text(
                    l10n.appName,
                    textAlign: TextAlign.center,
                    style: theme.text.title1.copyWith(
                      color: theme.palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: Spacing.xs),
                Text(
                  l10n.startPageTagline,
                  textAlign: TextAlign.center,
                  style: theme.text.body.copyWith(
                    color: theme.palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
