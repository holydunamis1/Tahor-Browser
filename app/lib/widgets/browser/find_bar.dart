import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/providers/find_provider.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/icon_chip.dart';
import '../core/premium_text_field.dart';
import '../icons/semantic_icons.dart';

/// The find-in-page bar. It takes the place of the navigation bar and sits
/// directly above the keyboard.
class FindBar extends StatefulWidget {
  const FindBar({super.key, required this.find});

  final FindProvider find;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  late final TextEditingController _text = TextEditingController(
    text: widget.find.value.query,
  );
  final FocusNode _focus = FocusNode(debugLabel: 'find-bar');

  @override
  void initState() {
    super.initState();
    // The menu that opened the bar is still closing; ask for the keyboard
    // once this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.palette.bgPrimary,
        border: Border(top: BorderSide(color: theme.palette.borderSubtle)),
      ),
      child: Padding(
        padding: AppInsets.symmetric(
          horizontal: Spacing.s,
          vertical: Spacing.xs,
        ),
        child: ValueListenableBuilder<FindState>(
          valueListenable: widget.find,
          builder: (BuildContext context, FindState state, Widget? _) {
            final bool has = state.totalMatches > 0;
            return Row(
              children: <Widget>[
                Expanded(
                  child: PremiumTextField(
                    controller: _text,
                    focusNode: _focus,
                    hintText: l10n.findHint,
                    textInputAction: TextInputAction.search,
                    autocorrect: false,
                    showClearButton: false,
                    onChanged: widget.find.search,
                    onSubmitted: (_) => widget.find.next(),
                  ),
                ),
                if (state.query.isNotEmpty && state.counted) ...<Widget>[
                  const SizedBox(width: Spacing.s),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.findCount(
                        has ? state.activeMatch + 1 : 0,
                        state.totalMatches,
                      ),
                      style: theme.text.footnote.copyWith(
                        color: theme.palette.textSecondary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: Spacing.xs),
                IconChip(
                  glyph: AppIcons.chevronUp,
                  semanticLabel: l10n.findPrevious,
                  onTap: has ? widget.find.previous : null,
                ),
                IconChip(
                  glyph: AppIcons.chevronDown,
                  semanticLabel: l10n.findNext,
                  onTap: has ? widget.find.next : null,
                ),
                IconChip(
                  glyph: AppIcons.close,
                  semanticLabel: l10n.findClose,
                  onTap: widget.find.close,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
