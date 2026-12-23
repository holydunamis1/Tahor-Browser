import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/app_scope.dart';
import '../../core/constants/spacing.dart';
import '../../core/models/download_item.dart';
import '../../core/theme/theme_builder.dart';
import '../../core/utils/formatters.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/primary_button.dart';

/// The status of [item] as one word.
String downloadStatusLabel(DownloadStatus status, AppLocalizations l10n) =>
    switch (status) {
      DownloadStatus.queued => l10n.downloadStatusQueued,
      DownloadStatus.running => l10n.downloadStatusRunning,
      DownloadStatus.paused => l10n.downloadStatusPaused,
      DownloadStatus.completed => l10n.downloadStatusCompleted,
      DownloadStatus.failed => l10n.downloadStatusFailed,
      DownloadStatus.canceled => l10n.downloadStatusCanceled,
    };

/// A thin bar showing how much has arrived; empty while the size is unknown.
class DownloadBar extends StatelessWidget {
  const DownloadBar({super.key, required this.fraction});

  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return SizedBox(
      height: Spacing.xs,
      child: ColoredBox(
        color: theme.palette.bgSecondary,
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: fraction ?? 0,
          heightFactor: 1,
          child: ColoredBox(color: theme.palette.textPrimary),
        ),
      ),
    );
  }
}

/// How much of a download has arrived, as text.
String downloadAmount(DownloadProgress progress, AppLocalizations l10n) {
  final String locale = l10n.localeName;
  final int? total = progress.totalBytes;
  final String received = formatBytes(progress.receivedBytes, locale: locale);
  if (total == null) {
    // Nothing to report yet is not the same as an empty file.
    return progress.receivedBytes == 0 ? l10n.downloadSizeUnknown : received;
  }
  // A whole file needs no "of".
  if (progress.receivedBytes >= total) {
    return formatBytes(total, locale: locale);
  }
  return l10n.downloadProgressOf(received, formatBytes(total, locale: locale));
}

/// Asks whether to save a file. Dismissing the sheet means no.
Future<bool> showDownloadConfirm({
  required BuildContext context,
  required DownloadPrompt prompt,
}) async {
  final bool? yes = await showPremiumBottomSheet<bool>(
    context: context,
    title: context.l10n.downloadConfirmTitle,
    builder: (BuildContext sheet) {
      final l10n = sheet.l10n;
      final theme = AppTheme.of(sheet);
      final int? size = prompt.sizeBytes;
      final String? host = prompt.host;
      final String details = <String>[
        size == null
            ? l10n.downloadSizeUnknown
            : formatBytes(size, locale: l10n.localeName),
        if (host != null && host.isNotEmpty) host,
      ].join(' · ');
      return Padding(
        padding: AppInsets.all(Spacing.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              prompt.fileName,
              style: theme.text.body.copyWith(color: theme.palette.textPrimary),
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              details,
              style: theme.text.caption.copyWith(
                color: theme.palette.textSecondary,
              ),
            ),
            const SizedBox(height: Spacing.m),
            PrimaryButton(
              label: l10n.downloadSave,
              onPressed: () => Navigator.of(sheet).pop(true),
            ),
            const SizedBox(height: Spacing.s),
            Center(
              child: TextActionButton(
                label: l10n.dialogCancel,
                onPressed: () => Navigator.of(sheet).pop(false),
              ),
            ),
          ],
        ),
      );
    },
  );
  return yes ?? false;
}

/// What the confirmation turns into: the download's progress, with Pause,
/// Resume and Cancel. Closing it leaves the download running.
Future<void> showDownloadProgressSheet({
  required BuildContext context,
  required AppDependencies deps,
  required String id,
}) {
  return showPremiumBottomSheet<void>(
    context: context,
    builder: (BuildContext sheet) => ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        deps.downloads,
        deps.downloads.progressOf(id),
      ]),
      builder: (BuildContext context, Widget? _) {
        final DownloadItem? item = deps.downloads.byId(id);
        if (item == null) {
          return const SizedBox.shrink();
        }
        final l10n = context.l10n;
        final theme = AppTheme.of(context);
        final DownloadProgress progress = item.isActive
            ? deps.downloads.progressOf(id).value
            : item.progress;
        return Padding(
          padding: AppInsets.all(Spacing.m),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                item.fileName,
                style: theme.text.body.copyWith(
                  color: theme.palette.textPrimary,
                ),
              ),
              const SizedBox(height: Spacing.xs),
              Text(
                '${downloadStatusLabel(item.status, l10n)} · '
                '${downloadAmount(progress, l10n)}',
                style: theme.text.caption.copyWith(
                  color: theme.palette.textSecondary,
                ),
              ),
              const SizedBox(height: Spacing.s),
              DownloadBar(
                fraction: item.status == DownloadStatus.completed
                    ? 1
                    : progress.fraction,
              ),
              const SizedBox(height: Spacing.s),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: Spacing.s,
                children: <Widget>[
                  if (item.canPause)
                    TextActionButton(
                      label: l10n.downloadPause,
                      onPressed: () =>
                          unawaited(deps.downloadService.pause(id)),
                    ),
                  if (item.canResume)
                    TextActionButton(
                      label: l10n.downloadResume,
                      onPressed: () =>
                          unawaited(deps.downloadService.resume(id)),
                    ),
                  if (item.canCancel)
                    TextActionButton(
                      label: l10n.dialogCancel,
                      destructive: true,
                      onPressed: () =>
                          unawaited(deps.downloadService.cancel(id)),
                    ),
                  TextActionButton(
                    label: l10n.downloadHide,
                    onPressed: () => Navigator.of(sheet).pop(),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}
