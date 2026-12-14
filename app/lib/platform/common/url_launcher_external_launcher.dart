import 'package:flutter/foundation.dart';
import 'package:open_file/open_file.dart' as open_file;
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../core/contracts/external_launcher.dart';

/// Starts [uri] outside the app and says whether anything handled it.
typedef UrlLaunchFunction = Future<bool> Function(Uri uri);

/// Opens the file at a path in another app and says whether one did.
typedef FileOpenFunction = Future<bool> Function(String path, String? mimeType);

/// [ExternalLauncher] over `url_launcher` and `open_file`.
class UrlLauncherExternalLauncher implements ExternalLauncher {
  UrlLauncherExternalLauncher({
    UrlLaunchFunction? launch,
    FileOpenFunction? openFile,
  }) : _launch = launch ?? _systemLaunch,
       _openFile = openFile ?? _systemOpenFile;

  final UrlLaunchFunction _launch;
  final FileOpenFunction _openFile;

  static Future<bool> _systemOpenFile(String path, String? mimeType) async {
    final open_file.OpenResult result = await open_file.OpenFile.open(
      path,
      type: mimeType,
    );
    return result.type == open_file.ResultType.done;
  }

  static Future<bool> _systemLaunch(Uri uri) =>
      launcher.launchUrl(uri, mode: launcher.LaunchMode.externalApplication);

  /// Schemes that must never be handed to another app: they run code in the
  /// browser or reach local files.
  static const Set<String> blockedSchemes = <String>{
    'javascript',
    'vbscript',
    'file',
    'data',
    'blob',
    'content',
    'filesystem',
    'about',
  };

  /// Launches [uri], turning any platform failure into `false`.
  @protected
  Future<bool> launch(Uri uri) async {
    try {
      return await _launch(uri);
    } on Exception {
      return false;
    }
  }

  @override
  Future<bool> openInSystemBrowser(Uri uri) {
    final String scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return Future<bool>.value(false);
    }
    return launch(uri);
  }

  @override
  Future<bool> openExternalApp(Uri uri) {
    final String scheme = uri.scheme.toLowerCase();
    if (scheme.isEmpty || blockedSchemes.contains(scheme)) {
      return Future<bool>.value(false);
    }
    return launch(uri);
  }

  @override
  Future<bool> openFile(String path, {String? mimeType}) async {
    if (path.isEmpty) {
      return false;
    }
    try {
      return await _openFile(path, mimeType);
    } on Exception {
      return false;
    }
  }
}
