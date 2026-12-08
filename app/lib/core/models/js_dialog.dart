import 'package:flutter/foundation.dart';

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

  /// A dialog nobody answered: dismissed, not shown, or suppressed.
  static const JsDialogResult dismissed = JsDialogResult(accepted: false);

  /// True for OK. A dismissed or cancelled dialog is false.
  final bool accepted;

  /// What was typed, for a prompt that was accepted.
  final String? text;

  /// True when the person asked for no more dialogs from this page.
  final bool prevent;
}
