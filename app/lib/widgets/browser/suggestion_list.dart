import 'package:flutter/widgets.dart';

import '../../core/services/suggestion_service.dart';
import '../../core/theme/theme_builder.dart';
import '../core/premium_row.dart';
import '../icons/semantic_icons.dart';

/// The suggestions, over the page while the address bar is being typed in.
class SuggestionList extends StatelessWidget {
  const SuggestionList({super.key, required this.items, required this.onPick});

  final List<Suggestion> items;
  final ValueChanged<Suggestion> onPick;

  @override
  Widget build(BuildContext context) {
    // A tap here is part of using the address bar, not a tap outside it.
    return TextFieldTapRegion(
      child: ColoredBox(
        color: AppTheme.of(context).palette.bgPrimary,
        child: ListView(
          padding: EdgeInsets.zero,
          children: <Widget>[
            for (final Suggestion s in items)
              PremiumRow(
                key: ValueKey<String>('suggestion-${s.url}'),
                title: s.title.isEmpty ? s.url : s.title,
                subtitle: s.host,
                leading: switch (s.kind) {
                  SuggestionKind.bookmark => AppIcons.bookmark,
                  SuggestionKind.tab => AppIcons.globe,
                  SuggestionKind.history => AppIcons.history,
                },
                showChevron: false,
                onTap: () => onPick(s),
              ),
          ],
        ),
      ),
    );
  }
}
