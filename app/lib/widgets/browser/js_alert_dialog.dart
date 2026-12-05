import 'package:flutter/widgets.dart';

import '../../core/constants/spacing.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_dialog.dart';
import '../core/premium_text_field.dart';
import '../settings/setting_switch.dart';

/// The three JavaScript dialogs.
enum JsDialogKind { alert, confirm, prompt }

/// What the person did with a JavaScript dialog.
@immutable
class JsDialogResult {
  const JsDialogResult({
    required this.accepted,
    this.text,
    this.prevent = false,
  });

  /// True for OK. A dismissed or cancelled dialog is false.
  final bool accepted;

  /// What was typed, for a prompt that was accepted.
  final String? text;

  /// True when the person asked for no more dialogs from this page.
  final bool prevent;
}

/// Shows a page's alert, confirm or prompt, with the page's [host] in the
/// title so it is clear who is speaking. [offerPrevent] adds the switch that
/// stops further dialogs (see `JsDialogGate`).
Future<JsDialogResult> showJsDialog({
  required BuildContext context,
  required JsDialogKind kind,
  required String host,
  required String message,
  String? defaultValue,
  bool offerPrevent = false,
}) async {
  final JsDialogResult? result = await showPremiumDialog<JsDialogResult>(
    context: context,
    builder: (BuildContext context) => _JsDialog(
      kind: kind,
      host: host,
      message: message,
      defaultValue: defaultValue,
      offerPrevent: offerPrevent,
    ),
  );
  return result ?? const JsDialogResult(accepted: false);
}

class _JsDialog extends StatefulWidget {
  const _JsDialog({
    required this.kind,
    required this.host,
    required this.message,
    required this.defaultValue,
    required this.offerPrevent,
  });

  final JsDialogKind kind;
  final String host;
  final String message;
  final String? defaultValue;
  final bool offerPrevent;

  @override
  State<_JsDialog> createState() => _JsDialogState();
}

class _JsDialogState extends State<_JsDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.defaultValue ?? '',
  );
  bool _prevent = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _finish({required bool accepted}) {
    Navigator.of(context).pop(
      JsDialogResult(
        accepted: accepted,
        text: accepted && widget.kind == JsDialogKind.prompt
            ? _text.text
            : null,
        prevent: _prevent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return PremiumDialog(
      title: l10n.jsDialogTitle(widget.host),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // A long message scrolls instead of pushing the buttons away.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: Text(
                widget.message,
                textAlign: TextAlign.center,
                style: theme.text.body.copyWith(
                  color: theme.palette.textSecondary,
                ),
              ),
            ),
          ),
          if (widget.kind == JsDialogKind.prompt) ...<Widget>[
            const SizedBox(height: Spacing.m),
            PremiumTextField(
              controller: _text,
              autofocus: true,
              showClearButton: false,
              semanticLabel: widget.message,
              onSubmitted: (_) => _finish(accepted: true),
            ),
          ],
          if (widget.offerPrevent) ...<Widget>[
            const SizedBox(height: Spacing.s),
            SettingSwitch(
              title: l10n.jsDialogPrevent,
              value: _prevent,
              onChanged: (bool on) => setState(() => _prevent = on),
            ),
          ],
        ],
      ),
      primary: DialogAction(
        label: l10n.jsDialogOk,
        onPressed: () => _finish(accepted: true),
      ),
      secondary: widget.kind == JsDialogKind.alert
          ? null
          : DialogAction(
              label: l10n.dialogCancel,
              onPressed: () => _finish(accepted: false),
            ),
    );
  }
}
