import 'package:permission_handler/permission_handler.dart';

import '../../core/contracts/permissions.dart';
import '../../core/models/site_setting.dart';

/// [Permissions] over `permission_handler`.
///
/// Location is the "when in use" permission: a page only gets the position
/// while the person is using the browser.
class PermissionHandlerPermissions implements Permissions {
  const PermissionHandlerPermissions();

  Permission _permission(SitePermissionKind kind) => switch (kind) {
    SitePermissionKind.camera => Permission.camera,
    SitePermissionKind.microphone => Permission.microphone,
    SitePermissionKind.location => Permission.locationWhenInUse,
  };

  @override
  Future<OsPermissionStatus> status(SitePermissionKind kind) async =>
      osStatusFor(await _permission(kind).status);

  @override
  Future<OsPermissionStatus> request(SitePermissionKind kind) async =>
      osStatusFor(await _permission(kind).request());

  @override
  Future<bool> openSettings() => openAppSettings();

  @override
  Future<bool> notificationsGranted() async =>
      osStatusFor(await Permission.notification.status) ==
      OsPermissionStatus.granted;

  @override
  Future<bool> requestNotifications() async =>
      osStatusFor(await Permission.notification.request()) ==
      OsPermissionStatus.granted;
}

/// The contract's status for the plugin's.
///
/// `limited` and `provisional` only exist for photos and notifications; for
/// the three permissions used here they cannot occur, and are treated as
/// granted because the system has allowed some use.
OsPermissionStatus osStatusFor(PermissionStatus status) {
  if (status.isGranted || status.isLimited || status.isProvisional) {
    return OsPermissionStatus.granted;
  }
  if (status.isPermanentlyDenied) {
    return OsPermissionStatus.permanentlyDenied;
  }
  if (status.isRestricted) {
    return OsPermissionStatus.restricted;
  }
  return OsPermissionStatus.denied;
}
