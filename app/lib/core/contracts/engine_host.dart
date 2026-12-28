import 'package:flutter/foundation.dart';

import '../models/js_dialog.dart';
import '../models/site_setting.dart';

/// A page's alert, confirm or prompt.
@immutable
class JsDialogRequest {
  const JsDialogRequest({
    required this.tabId,
    required this.kind,
    required this.url,
    required this.message,
    this.defaultValue,
  });

  final String tabId;
  final JsDialogKind kind;

  /// The page that is speaking, when the engine knows it.
  final Uri? url;
  final String message;

  /// What a prompt starts with.
  final String? defaultValue;
}

/// A page asking for a window of its own (`window.open`, `target=_blank`).
@immutable
class NewWindowRequest {
  const NewWindowRequest({
    required this.openerTabId,
    required this.windowId,
    required this.url,
    required this.hasGesture,
  });

  final String openerTabId;

  /// The engine's handle for the window. A view built with it becomes the
  /// window, so the page that opened it can still talk to it.
  final int windowId;

  /// Where the window is going, when that is known up front. A script that
  /// opens a blank window and navigates it later gives null.
  final Uri? url;

  /// True when a tap caused it.
  final bool hasGesture;
}

/// A page asking for camera, microphone or location.
@immutable
class PermissionAsk {
  const PermissionAsk({
    required this.tabId,
    required this.origin,
    required this.kinds,
  });

  final String tabId;

  /// The page asking.
  final Uri? origin;
  final List<SitePermissionKind> kinds;
}

/// A long press on a link, an image, or an image that is a link.
@immutable
class LongPressTarget {
  const LongPressTarget({required this.tabId, this.link, this.image})
    : assert(link != null || image != null);

  final String tabId;
  final Uri? link;
  final Uri? image;
}

/// A download the page asked for, as the web view reports it.
@immutable
class DownloadOffer {
  const DownloadOffer({
    required this.url,
    this.userAgent,
    this.mimeType,
    this.contentLength,
    this.suggestedFilename,
    this.navigation = true,
  });

  final Uri url;

  /// Whether the web view was going there. False when the person picked a
  /// file that a page shows, as with Save image.
  final bool navigation;

  /// The web view's user agent; not every platform says.
  final String? userAgent;
  final String? mimeType;

  /// The size the server announced, or null when it did not.
  final int? contentLength;

  /// The name from `Content-Disposition` or the address.
  final String? suggestedFilename;
}

/// What the person is told about a download, by name where there is one.
enum DownloadNotice {
  started,
  saved,
  notSupported,
  tooLarge,
  resendFailed,
  failed,
}

/// What the engine needs from the app while a page is waiting: an answer for
/// a dialog or a permission, or a tab for a new window. The web view calls
/// back into these and holds the page until the future completes, so every
/// method must finish and must not throw.
///
/// Implemented in `core/` by the host service; the screen supplies the
/// widgets that talk to the person.
abstract interface class EngineHost {
  /// Shows a dialog from the page in [JsDialogRequest.tabId]. A dismissed
  /// dialog is [JsDialogResult.dismissed].
  Future<JsDialogResult> showJsDialog(JsDialogRequest request);

  /// Makes a tab for a window the page asked for. True when the engine may
  /// build a view for [NewWindowRequest.windowId]; false when the window is
  /// refused (no tap, too many tabs).
  Future<bool> openWindow(NewWindowRequest request);

  /// The page called `window.close()`.
  void closeWindow(String tabId);

  /// Which of the requested permissions the page gets. The answer is a
  /// subset of [PermissionAsk.kinds]; empty means all are refused.
  Future<Set<SitePermissionKind>> requestPermissions(PermissionAsk ask);

  /// True when the person chose to continue to [url]'s host despite its
  /// certificate, for this session.
  bool isCertificateAllowed(Uri url);

  /// The certificate of [url] was refused and the page did not load.
  void certificateRefused(String tabId, Uri url, String detail);

  /// The main frame of [tabId] was going to a PDF. The web view did not load
  /// it; show it in the PDF viewer.
  void openPdf(String tabId, Uri url);

  /// The person pressed and held a link or an image.
  void longPressed(LongPressTarget target);

  /// The page in [tabId] started a download the web view cannot save itself.
  Future<void> downloadRequested(String tabId, DownloadOffer offer);

  /// A message from the page script that sends blobs and forms; the answer
  /// is `ok` to carry on or `abort` to stop. Only the main frame is asked.
  Future<String> blobMessage(String tabId, Object? message);

  /// A page started loading in the main frame of [tabId].
  void pageStarted(String tabId);

  /// A page in [tabId] went into or out of full screen.
  void fullscreenChanged(String tabId, {required bool isFullscreen});

  /// The renderer behind [tabId] is gone (a crash or the system took the
  /// memory). The view is unusable and must be rebuilt.
  void rendererLost(String tabId, {required bool didCrash});
}
