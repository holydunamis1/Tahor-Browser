import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/constants/spacing.dart';
import '../core/contracts/pdf_viewer.dart';
import '../core/error/error_taxonomy.dart';
import '../core/services/pdf_fetch_service.dart';
import '../core/theme/theme_builder.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/empty_state.dart';
import '../widgets/core/error_state.dart';
import '../widgets/core/icon_chip.dart';
import '../widgets/core/premium_dialog.dart';
import '../widgets/core/premium_text_field.dart';
import '../widgets/core/primary_button.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/icons/semantic_icons.dart';
import '../widgets/pdf/pdf_pages_view.dart';

/// Our own PDF viewer: fetches the file, opens it with the PDF engine and
/// shows its pages in a column that can be panned and pinched.
class PdfScreen extends StatefulWidget {
  const PdfScreen({super.key, required this.url});

  final Uri url;

  @override
  State<PdfScreen> createState() => _PdfScreenState();
}

enum _Stage { loading, ready, failed }

class _PdfScreenState extends State<PdfScreen> {
  _Stage _stage = _Stage.loading;

  /// What went wrong, when [_stage] is failed.
  Object? _failure;

  /// 0 to 1 while the size is known; null before that.
  double? _progress;

  Uint8List? _bytes;
  PdfDocumentSession? _session;
  List<({double width, double height})> _sizes =
      const <({double width, double height})>[];
  int _page = 0;
  bool _disposed = false;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The scope cannot be read in initState, so the first load starts here.
    if (!_started) {
      _started = true;
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_session?.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    final deps = AppScope.of(context);
    setState(() {
      _stage = _Stage.loading;
      _failure = null;
      _progress = null;
    });
    try {
      final Uint8List bytes =
          _bytes ??
          await deps.pdfFetch.fetch(
            widget.url,
            onProgress: (int received, int? total) {
              if (!_disposed && total != null && total > 0 && mounted) {
                setState(() => _progress = received / total);
              }
            },
          );
      _bytes = bytes;
      final PdfDocumentSession? session = await _open(deps.pdfRenderer, bytes);
      if (session == null) {
        // The person closed the password prompt: leave the viewer.
        if (mounted) {
          Navigator.of(context).pop();
        }
        return;
      }
      final List<({double width, double height})> sizes =
          <({double width, double height})>[
            for (int i = 0; i < session.pageCount; i++)
              await session.pageSize(i),
          ];
      if (_disposed) {
        unawaited(session.dispose());
        return;
      }
      setState(() {
        _session = session;
        _sizes = sizes;
        _page = 0;
        _stage = _Stage.ready;
      });
    } on Object catch (error) {
      if (_disposed) {
        return;
      }
      setState(() {
        _failure = error;
        _stage = _Stage.failed;
      });
    }
  }

  /// Opens the file, asking for a password while it needs one. Null when the
  /// person closed the prompt.
  Future<PdfDocumentSession?> _open(
    PdfRenderer renderer,
    Uint8List bytes,
  ) async {
    String? password;
    while (true) {
      try {
        return await renderer.openBytes(bytes, password: password);
      } on PdfOpenException catch (e) {
        if (e.failure != PdfOpenFailure.needsPassword || !mounted) {
          rethrow;
        }
        password = await _askPassword(wrong: password != null);
        if (password == null) {
          return null;
        }
      }
    }
  }

  Future<String?> _askPassword({required bool wrong}) {
    final l10n = context.l10n;
    final TextEditingController controller = TextEditingController();
    return showPremiumDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => PremiumDialog(
        title: l10n.pdfPasswordTitle,
        message: wrong ? l10n.pdfPasswordWrong : null,
        content: PremiumTextField(
          controller: controller,
          hintText: l10n.pdfPasswordHint,
          semanticLabel: l10n.pdfPasswordHint,
          obscureText: true,
          autofocus: true,
          autocorrect: false,
          showClearButton: false,
          onSubmitted: (String text) => Navigator.of(dialogContext).pop(text),
        ),
        primary: DialogAction(
          label: l10n.pdfPasswordOpen,
          onPressed: () => Navigator.of(dialogContext).pop(controller.text),
        ),
        secondary: DialogAction(
          label: l10n.dialogCancel,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
      ),
    );
  }

  Widget _failed(BuildContext context) {
    final l10n = context.l10n;
    final deps = AppScope.of(context);
    final Object? failure = _failure;
    if (failure is AppError) {
      return ErrorState(error: failure, onRetry: () => unawaited(_start()));
    }
    final String text = switch (failure) {
      PdfFetchException(failure: PdfFetchFailure.tooLarge) => l10n.pdfTooLarge,
      PdfFetchException(failure: PdfFetchFailure.notPdf) => l10n.pdfNotPdf,
      PdfFetchException(failure: PdfFetchFailure.http, :final int? status) =>
        l10n.pdfHttpError(status ?? 0),
      _ => l10n.pdfInvalid,
    };
    return EmptyState(
      glyph: AppIcons.warning,
      title: text,
      action: PrimaryButton(
        label: l10n.pdfOpenInSystem,
        glyph: AppIcons.openExternal,
        onPressed: () =>
            unawaited(deps.launcher.openInSystemBrowser(widget.url)),
      ),
    );
  }

  Widget _loading(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    final double? progress = _progress;
    return Center(
      child: Padding(
        padding: AppInsets.all(Spacing.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              progress == null
                  ? l10n.pdfLoading
                  : l10n.pdfLoadingPercent((progress * 100).round()),
              style: theme.text.body.copyWith(
                color: theme.palette.textSecondary,
              ),
            ),
            const SizedBox(height: Spacing.m),
            SizedBox(
              width: 200,
              height: Spacing.xs,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.palette.bgTertiary,
                  borderRadius: theme.radii.pill(Spacing.xs),
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: (progress ?? 0.05).clamp(0.05, 1),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.palette.accent,
                        borderRadius: theme.radii.pill(Spacing.xs),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return AppScaffold(
      top: ScreenNavBar(
        title: widget.url.host,
        onBack: () => Navigator.of(context).pop(),
        actions: <Widget>[
          IconChip(
            glyph: AppIcons.share,
            semanticLabel: l10n.menuShare,
            onTap: () => unawaited(deps.share.shareUrl(widget.url)),
          ),
          IconChip(
            glyph: AppIcons.openExternal,
            semanticLabel: l10n.menuOpenInBrowser,
            onTap: () =>
                unawaited(deps.launcher.openInSystemBrowser(widget.url)),
          ),
        ],
      ),
      body: switch (_stage) {
        _Stage.loading => _loading(context),
        _Stage.failed => _failed(context),
        _Stage.ready => Stack(
          children: <Widget>[
            Positioned.fill(
              child: PdfPagesView(
                session: _session!,
                sizes: _sizes,
                onPageChanged: (int page) {
                  if (mounted && page != _page) {
                    setState(() => _page = page);
                  }
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: Spacing.l,
              child: Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.palette.bgSecondary,
                      borderRadius: theme.radii.pill(Spacing.xl),
                      border: Border.all(color: theme.palette.borderSubtle),
                    ),
                    child: Padding(
                      padding: AppInsets.symmetric(
                        horizontal: Spacing.m,
                        vertical: Spacing.s,
                      ),
                      child: Text(
                        l10n.pdfPageOf(_page + 1, _sizes.length),
                        style: theme.text.footnote.copyWith(
                          color: theme.palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      },
    );
  }
}
