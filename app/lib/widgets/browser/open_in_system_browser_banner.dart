import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/icon_chip.dart';
import '../core/icon_wrapper.dart';
import '../core/pressable.dart';
import '../icons/semantic_icons.dart';

/// Offered when a site refuses embedded web views (a Google sign-in, for
/// example): a line saying so, a button that opens the page in the system
/// browser, and a way to dismiss it. Whoever shows it remembers the dismissal
/// per host.
class OpenInSystemBrowserBanner extends StatelessWidget {
  const OpenInSystemBrowserBanner({
    super.key,
    required this.host,
    required this.onOpen,
    required this.onDismiss,
  });

  final String host;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return Padding(
      padding: AppInsets.symmetric(horizontal: Spacing.m),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.palette.bgSecondary,
          borderRadius: theme.radii.cardRadius,
          border: Border.all(color: theme.palette.borderSubtle),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: Spacing.m,
            top: Spacing.xs,
            bottom: Spacing.xs,
          ),
          child: Row(
            children: <Widget>[
              AppIcon(
                AppIcons.openExternal,
                role: AppIconRole.rowLeading,
                color: theme.palette.accent,
              ),
              const SizedBox(width: Spacing.s),
              Expanded(
                child: Text(
                  l10n.systemBrowserBanner(host),
                  style: theme.text.footnote.copyWith(
                    color: theme.palette.textPrimary,
                  ),
                ),
              ),
              Pressable(
                onTap: onOpen,
                child: Padding(
                  padding: AppInsets.symmetric(horizontal: Spacing.s),
                  child: Center(
                    child: Text(
                      l10n.systemBrowserOpen,
                      style: theme.text.callout.copyWith(
                        color: theme.palette.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              IconChip(
                glyph: AppIcons.close,
                semanticLabel: l10n.dismiss,
                onTap: onDismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
