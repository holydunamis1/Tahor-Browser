import '../models/site_setting.dart';

/// What the system says about one permission for the app.
enum OsPermissionStatus {
  granted,

  /// Not granted yet, and the system will show its prompt when asked.
  denied,

  /// The person refused for good: only the system settings can change it.
  permanentlyDenied,

  /// The device does not allow it (parental controls, no hardware).
  restricted,
}

/// The system-level permissions behind camera, microphone and location. A
/// page's answer is stored per site; the system's answer is per app, and both
/// must say yes before a page gets the feature.
abstract interface class Permissions {
  /// The current system status of [kind].
  Future<OsPermissionStatus> status(SitePermissionKind kind);

  /// Asks the system for [kind]. Returns the status afterwards; when the
  /// person already refused for good this returns without a prompt.
  Future<OsPermissionStatus> request(SitePermissionKind kind);

  /// Opens the app's page in the system settings.
  Future<bool> openSettings();

  /// Whether the app may show notifications (Android 13 and later, and
  /// iPhone, ask for this). Downloads show their progress in one.
  Future<bool> notificationsGranted();

  /// Asks to show notifications. True when it is granted, now or already.
  Future<bool> requestNotifications();
}
