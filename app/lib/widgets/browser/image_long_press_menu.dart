import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/utils/url_utils.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/premium_card.dart';
import '../icons/semantic_icons.dart';

/// What a long press on an image offers. B21a adds the link rows and B25 adds
/// Save image.
Future<void> showImageMenu({
  required BuildContext context,
  required String imageUrl,
  required VoidCallback onOpen,
  required VoidCallback onOpenInNewTab,
  required VoidCallback onCopyLink,
  required VoidCallback onShare,
}) {
  return showPremiumBottomSheet<void>(
    context: context,
    title: displayHostOf(imageUrl),
    builder: (BuildContext sheetContext) {
      final l10n = sheetContext.l10n;
      Widget row(String label, AppIconGlyph glyph, VoidCallback action) =>
          Padding(
            padding: AppInsets.symmetric(
              horizontal: Spacing.m,
              vertical: Spacing.xxs,
            ),
            child: PremiumCard(
              label: label,
              leading: glyph,
              showChevron: false,
              onTap: () {
                Navigator.of(sheetContext).pop();
                action();
              },
            ),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          row(l10n.imageMenuOpen, AppIcons.image, onOpen),
          row(l10n.imageMenuNewTab, AppIcons.add, onOpenInNewTab),
          row(l10n.imageMenuCopy, AppIcons.copy, onCopyLink),
          row(l10n.imageMenuShare, AppIcons.share, onShare),
          const SizedBox(height: Spacing.s),
        ],
      );
    },
  );
}
