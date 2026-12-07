import 'package:flutter/foundation.dart';

/// A person's answer to a permission prompt.
@immutable
class PermissionDecision {
  const PermissionDecision({required this.allow, required this.remember});

  final bool allow;

  /// True to store the answer for the site; false to apply it once.
  final bool remember;
}
