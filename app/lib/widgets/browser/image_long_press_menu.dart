import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/utils/url_utils.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/premium_card.dart';
import '../icons/semantic_icons.dart';

/// What a long press on a link or an image offers. A linked image shows the
/// link rows and then the image rows. Each action is given the address it is
/// about.
Future<void> showLongPressMenu({
  required BuildContext context,
  String? linkUrl,
  String? imageUrl,
  required ValueChanged<String> onOpen,
  required ValueChanged<String> onOpenInNewTab,
  required ValueChanged<String> onOpenInPrivateTab,
  required ValueChanged<String> onCopyLink,
  required ValueChanged<String> onShare,
  required ValueChanged<String> onSaveImage,
}) {
  assert(linkUrl != null || imageUrl != null);
  return showPremiumBottomSheet<void>(
    context: context,
    title: displayHostOf(linkUrl ?? imageUrl!),
    builder: (BuildContext sheetContext) {
      final l10n = sheetContext.l10n;
      Widget row(
        String label,
        AppIconGlyph glyph,
        ValueChanged<String> action,
        String url,
      ) => Padding(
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
            action(url);
          },
        ),
      );
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (linkUrl != null) ...<Widget>[
              row(l10n.linkMenuOpen, AppIcons.link, onOpen, linkUrl),
              row(l10n.linkMenuNewTab, AppIcons.add, onOpenInNewTab, linkUrl),
              row(
                l10n.linkMenuPrivateTab,
                AppIcons.lock,
                onOpenInPrivateTab,
                linkUrl,
              ),
              row(l10n.linkMenuCopy, AppIcons.copy, onCopyLink, linkUrl),
              row(l10n.linkMenuShare, AppIcons.share, onShare, linkUrl),
            ],
            if (imageUrl != null) ...<Widget>[
              row(l10n.imageMenuOpen, AppIcons.image, onOpen, imageUrl),
              row(l10n.imageMenuNewTab, AppIcons.add, onOpenInNewTab, imageUrl),
              row(l10n.imageMenuCopy, AppIcons.copy, onCopyLink, imageUrl),
              row(l10n.imageMenuShare, AppIcons.share, onShare, imageUrl),
              row(l10n.imageMenuSave, AppIcons.download, onSaveImage, imageUrl),
            ],
            const SizedBox(height: Spacing.s),
          ],
        ),
      );
    },
  );
}
