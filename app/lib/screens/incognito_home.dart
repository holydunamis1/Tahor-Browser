import 'package:flutter/widgets.dart';

import '../core/constants/design_tokens.dart';
import '../core/constants/spacing.dart';
import '../core/theme/theme_builder.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/core/icon_wrapper.dart';
import '../widgets/icons/semantic_icons.dart';

/// A blank private tab: what is and is not kept, in plain words.
class IncognitoHome extends StatelessWidget {
  const IncognitoHome({super.key, required this.sharesCookies});

  /// On Android private and normal tabs have one cookie store.
  final bool sharesCookies;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    Widget line(String text) => Padding(
      padding: AppInsets.only(top: Spacing.m),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.text.body.copyWith(color: theme.palette.textSecondary),
      ),
    );
    return ColoredBox(
      color: theme.palette.bgPrimary,
      child: Center(
        child: SingleChildScrollView(
          padding: AppInsets.all(Spacing.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const AppIcon(
                AppIcons.lock,
                role: AppIconRole.rowTrailing,
                color: incognitoAccent,
              ),
              const SizedBox(height: Spacing.s),
              Text(
                l10n.privateTab,
                style: theme.text.title2.copyWith(
                  color: theme.palette.textPrimary,
                ),
              ),
              line(l10n.privateNotSaved),
              line(l10n.privateStillKept),
              if (sharesCookies) line(l10n.privateShared),
            ],
          ),
        ),
      ),
    );
  }
}
