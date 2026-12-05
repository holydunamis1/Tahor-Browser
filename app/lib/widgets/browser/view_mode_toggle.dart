import 'package:flutter/widgets.dart';

import '../../l10n/l10n_extensions.dart';
import '../core/premium_toggle.dart';

/// The switch for the mobile or desktop version of a site. The control only
/// shows and changes the state; whoever places it (the menu, the site sheet)
/// decides what the state is stored in.
class ViewModeToggle extends StatelessWidget {
  const ViewModeToggle({
    super.key,
    required this.desktop,
    required this.onChanged,
  });

  /// True while the desktop version is chosen.
  final bool desktop;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PremiumToggle(
      value: desktop,
      onChanged: onChanged,
      semanticLabel: desktop ? l10n.viewModeDesktop : l10n.viewModeMobile,
    );
  }
}
