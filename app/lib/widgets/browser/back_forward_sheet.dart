import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/contracts/browser_engine.dart';
import '../../core/theme/theme_builder.dart';
import '../../core/utils/url_utils.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/icon_wrapper.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/premium_row.dart';
import '../icons/semantic_icons.dart';

/// The tab's session history, newest first, with the showing page marked.
Future<void> showBackForwardSheet({
  required BuildContext context,
  required List<HistoryEntry> entries,
  required ValueChanged<int> onSelected,
}) {
  return showPremiumBottomSheet<void>(
    context: context,
    title: context.l10n.historySheetTitle,
    builder: (BuildContext sheetContext) {
      final theme = AppTheme.of(sheetContext);
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final HistoryEntry entry in entries.reversed)
              Semantics(
                selected: entry.isCurrent,
                child: PremiumRow(
                  key: ValueKey<String>('history-${entry.index}'),
                  title: entry.title.isEmpty
                      ? displayHostOf(entry.url.toString())
                      : entry.title,
                  subtitle: displayHostOf(entry.url.toString()),
                  showChevron: false,
                  trailing: entry.isCurrent
                      ? AppIcon(AppIcons.check, color: theme.palette.accent)
                      : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    if (!entry.isCurrent) {
                      onSelected(entry.index);
                    }
                  },
                ),
              ),
            const SizedBox(height: Spacing.s),
          ],
        ),
      );
    },
  );
}
