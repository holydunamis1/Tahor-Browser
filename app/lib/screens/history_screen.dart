import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/constants/spacing.dart';
import '../core/models/history_entry.dart';
import '../core/utils/formatters.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/empty_state.dart';
import '../widgets/core/premium_dialog.dart';
import '../widgets/core/premium_row.dart';
import '../widgets/core/premium_text_field.dart';
import '../widgets/core/primary_button.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/core/section_header.dart';
import '../widgets/icons/semantic_icons.dart';
import '../widgets/settings/setting_switch.dart';

/// Visited pages by day, with search. History is off until the person turns it
/// on here.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  String _day(DateTime at, BuildContext context) {
    final DateTime now = DateTime.now();
    final DateTime day = DateTime(at.year, at.month, at.day);
    if (day == DateTime(now.year, now.month, now.day)) {
      return context.l10n.historyToday;
    }
    if (day == DateTime(now.year, now.month, now.day - 1)) {
      return context.l10n.historyYesterday;
    }
    return formatDate(at, locale: context.l10n.localeName);
  }

  Future<void> _confirmClear(AppDependencies deps) async {
    final l10n = context.l10n;
    final bool? yes = await showPremiumDialog<bool>(
      context: context,
      builder: (BuildContext dialog) => PremiumDialog(
        title: l10n.historyClearTitle,
        message: l10n.historyClearBody,
        primary: DialogAction(
          label: l10n.historyClear,
          destructive: true,
          onPressed: () => Navigator.of(dialog).pop(true),
        ),
        secondary: DialogAction(
          label: l10n.dialogCancel,
          onPressed: () => Navigator.of(dialog).pop(),
        ),
      ),
    );
    if (yes ?? false) {
      await deps.history.clear();
    }
  }

  void _openPage(AppDependencies deps, HistoryEntry entry) {
    Navigator.of(context).pop();
    deps.tabs.navigate(entry.url);
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        deps.history,
        deps.settings,
        _query,
      ]),
      builder: (BuildContext context, Widget? _) {
        final bool enabled = deps.settings.value.historyEnabled;
        final List<HistoryEntry> found = deps.history.search(_query.text);
        final List<Widget> rows = <Widget>[];
        String? day;
        for (final HistoryEntry entry in found) {
          final String label = _day(entry.visitedAt, context);
          if (label != day) {
            day = label;
            rows.add(SectionHeader(title: label));
          }
          rows.add(
            PremiumRow(
              key: ValueKey<String>('history-${entry.id}'),
              title: entry.label,
              subtitle: entry.host,
              showChevron: false,
              onTap: () => _openPage(deps, entry),
              trailing: TextActionButton(
                label: l10n.downloadRemove,
                destructive: true,
                onPressed: () => unawaited(deps.history.delete(entry.id)),
              ),
            ),
          );
        }
        return AppScaffold(
          top: ScreenNavBar(
            title: l10n.historyTitle,
            onBack: () => Navigator.of(context).pop(),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SettingSwitch(
                title: l10n.historySave,
                subtitle: l10n.historySaveHint,
                value: enabled,
                onChanged: (bool on) =>
                    unawaited(deps.settings.setHistoryEnabled(on)),
              ),
              if (deps.history.value.isNotEmpty) ...<Widget>[
                Padding(
                  padding: AppInsets.symmetric(horizontal: Spacing.m),
                  child: PremiumTextField(
                    controller: _query,
                    hintText: l10n.historySearch,
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextActionButton(
                    label: l10n.historyClear,
                    destructive: true,
                    onPressed: () => unawaited(_confirmClear(deps)),
                  ),
                ),
              ],
              Expanded(
                child: rows.isEmpty
                    ? EmptyState(
                        glyph: AppIcons.history,
                        title: deps.history.value.isEmpty
                            ? l10n.historyEmptyTitle
                            : l10n.historyNoMatch,
                        subtitle: enabled
                            ? l10n.historyEmptyOn
                            : l10n.historyEmptyOff,
                      )
                    : ListView(children: rows),
              ),
            ],
          ),
        );
      },
    );
  }
}
