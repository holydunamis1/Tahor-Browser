import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/constants/spacing.dart';
import '../core/models/download_item.dart';
import '../core/theme/theme_builder.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/browser/download_sheet.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/empty_state.dart';
import '../widgets/core/premium_chip.dart';
import '../widgets/core/premium_dialog.dart';
import '../widgets/core/premium_row.dart';
import '../widgets/core/primary_button.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/icons/semantic_icons.dart';

/// Every download, newest first, with what can be done to each.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: deps.downloads,
      builder: (BuildContext context, Widget? _) {
        final List<DownloadItem> items = deps.downloads.value;
        return AppScaffold(
          top: ScreenNavBar(
            title: l10n.downloadsTitle,
            onBack: () => Navigator.of(context).pop(),
          ),
          body: items.isEmpty
              ? EmptyState(
                  glyph: AppIcons.download,
                  title: l10n.downloadsEmptyTitle,
                  subtitle: l10n.downloadsEmptyBody,
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (BuildContext context, int index) =>
                      _DownloadRow(
                        key: ValueKey<String>('download-${items[index].id}'),
                        item: items[index],
                      ),
                ),
        );
      },
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({super.key, required this.item});

  final DownloadItem item;

  Future<void> _open(AppDependencies deps, BuildContext context) async {
    final String? path = item.savedPath;
    final String failed = context.l10n.downloadCannotOpen;
    if (path == null ||
        !await deps.launcher.openFile(path, mimeType: item.mimeType)) {
      deps.feedback.show(failed, isError: true);
    }
  }

  Future<void> _delete(AppDependencies deps, BuildContext context) async {
    final l10n = context.l10n;
    final bool shared = item.isInSharedStorage;
    // Null: dismissed. False: the entry only. True: the file too.
    final bool? file = await showPremiumDialog<bool>(
      context: context,
      builder: (BuildContext dialog) => PremiumDialog(
        title: l10n.downloadRemoveTitle,
        message: shared
            ? l10n.downloadRemoveSharedBody(item.fileName)
            : l10n.downloadRemoveOwnBody(item.fileName),
        primary: shared
            ? DialogAction(
                label: l10n.downloadRemoveFromList,
                onPressed: () => Navigator.of(dialog).pop(false),
              )
            : DialogAction(
                label: l10n.downloadRemove,
                destructive: true,
                onPressed: () => Navigator.of(dialog).pop(true),
              ),
        secondary: shared
            ? DialogAction(
                label: l10n.downloadDeleteFile,
                destructive: true,
                onPressed: () => Navigator.of(dialog).pop(true),
              )
            : DialogAction(
                label: l10n.dialogCancel,
                onPressed: () => Navigator.of(dialog).pop(),
              ),
      ),
    );
    if (file == null) {
      return;
    }
    final String failed = l10n.downloadDeleteFailed;
    if (!await deps.downloadService.delete(item.id, deleteFile: file)) {
      deps.feedback.show(failed, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    final bool saved =
        item.status == DownloadStatus.completed && item.savedPath != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ValueListenableBuilder<DownloadProgress>(
          valueListenable: deps.downloads.progressOf(item.id),
          builder: (BuildContext context, DownloadProgress live, Widget? _) {
            final DownloadProgress progress = item.isActive
                ? live
                : item.progress;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                PremiumRow(
                  title: item.fileName,
                  subtitle: downloadAmount(progress, l10n),
                  leading: AppIcons.download,
                  showChevron: false,
                  trailing: PremiumChip(
                    label: downloadStatusLabel(item.status, l10n),
                  ),
                  onTap: saved ? () => unawaited(_open(deps, context)) : null,
                ),
                if (item.isActive)
                  Padding(
                    padding: AppInsets.symmetric(horizontal: Spacing.m),
                    child: DownloadBar(fraction: progress.fraction),
                  ),
              ],
            );
          },
        ),
        Padding(
          padding: AppInsets.symmetric(horizontal: Spacing.m),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: Spacing.s,
            children: <Widget>[
              if (saved) ...<Widget>[
                TextActionButton(
                  label: l10n.downloadOpen,
                  onPressed: () => unawaited(_open(deps, context)),
                ),
                TextActionButton(
                  label: l10n.downloadShare,
                  onPressed: () => unawaited(
                    deps.share.shareFile(
                      item.savedPath!,
                      mimeType: item.mimeType,
                    ),
                  ),
                ),
              ],
              if (item.canPause)
                TextActionButton(
                  label: l10n.downloadPause,
                  onPressed: () =>
                      unawaited(deps.downloadService.pause(item.id)),
                ),
              if (item.canResume)
                TextActionButton(
                  label: l10n.downloadResume,
                  onPressed: () =>
                      unawaited(deps.downloadService.resume(item.id)),
                ),
              if (item.canRetry)
                TextActionButton(
                  label: l10n.downloadRetry,
                  onPressed: () =>
                      unawaited(deps.downloadService.retry(item.id)),
                ),
              if (item.canCancel)
                TextActionButton(
                  label: l10n.dialogCancel,
                  destructive: true,
                  onPressed: () =>
                      unawaited(deps.downloadService.cancel(item.id)),
                )
              else
                TextActionButton(
                  label: l10n.downloadRemove,
                  destructive: true,
                  onPressed: () => unawaited(_delete(deps, context)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
