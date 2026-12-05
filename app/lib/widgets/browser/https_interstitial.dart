import 'package:flutter/widgets.dart';

import '../../core/constants/icon_sizes.dart';
import '../../core/constants/spacing.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/icon_wrapper.dart';
import '../core/primary_button.dart';
import '../icons/semantic_icons.dart';

/// Why a warning page is shown.
enum InterstitialKind {
  /// The HTTPS upgrade failed: the site has no secure version.
  httpsUnavailable,

  /// The site's certificate could not be trusted.
  certificate,
}

/// A full-page warning with a safe primary action. For a missing secure
/// version, loading the insecure page once is a plain text button. For a
/// certificate error, going on is hidden behind a details expander, in the
/// error colour, and the caller allows it for this visit only.
class HttpsInterstitial extends StatefulWidget {
  const HttpsInterstitial({
    super.key,
    required this.kind,
    required this.host,
    required this.onGoBack,
    required this.onContinue,
    this.detail,
  });

  final InterstitialKind kind;
  final String host;

  /// The technical reason, shown in the details of a certificate error.
  final String? detail;
  final VoidCallback onGoBack;
  final VoidCallback onContinue;

  @override
  State<HttpsInterstitial> createState() => _HttpsInterstitialState();
}

class _HttpsInterstitialState extends State<HttpsInterstitial> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    final bool certificate = widget.kind == InterstitialKind.certificate;
    return ColoredBox(
      color: theme.palette.bgPrimary,
      child: Center(
        child: SingleChildScrollView(
          padding: AppInsets.all(Spacing.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: SizedBox.square(
                  dimension: IconSizes.hero + Spacing.l,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.palette.bgSecondary,
                      borderRadius: theme.radii.cardRadius,
                    ),
                    child: Center(
                      child: AppIcon(
                        AppIcons.warning,
                        role: AppIconRole.hero,
                        color: theme.palette.warning,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Spacing.l),
              Semantics(
                header: true,
                child: Text(
                  certificate ? l10n.certTitle : l10n.httpsFailedTitle,
                  textAlign: TextAlign.center,
                  style: theme.text.title2.copyWith(
                    color: theme.palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: Spacing.s),
              Text(
                certificate
                    ? l10n.certMessage(widget.host)
                    : l10n.httpsFailedMessage(widget.host),
                textAlign: TextAlign.center,
                style: theme.text.body.copyWith(
                  color: theme.palette.textSecondary,
                ),
              ),
              const SizedBox(height: Spacing.l),
              PrimaryButton(
                label: l10n.httpsGoBack,
                onPressed: widget.onGoBack,
              ),
              const SizedBox(height: Spacing.xs),
              if (!certificate)
                TextActionButton(
                  label: l10n.httpsContinue,
                  onPressed: widget.onContinue,
                )
              else ...<Widget>[
                TextActionButton(
                  label: l10n.certDetails,
                  onPressed: () => setState(() => _expanded = !_expanded),
                ),
                if (_expanded) ...<Widget>[
                  if (widget.detail != null && widget.detail!.isNotEmpty)
                    Padding(
                      padding: AppInsets.symmetric(vertical: Spacing.s),
                      child: Text(
                        widget.detail!,
                        textAlign: TextAlign.center,
                        style: theme.text.footnote.copyWith(
                          color: theme.palette.textTertiary,
                        ),
                      ),
                    ),
                  TextActionButton(
                    label: l10n.certProceed,
                    destructive: true,
                    onPressed: widget.onContinue,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
