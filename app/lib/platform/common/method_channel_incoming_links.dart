import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/contracts/incoming_links.dart';

/// Links from other apps, over the `tahorbrowser/links` channel: the native
/// side answers `initialLink` and calls `link` for each later one.
class MethodChannelIncomingLinks implements IncomingLinks {
  MethodChannelIncomingLinks([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('tahorbrowser/links') {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  final StreamController<Uri> _links = StreamController<Uri>.broadcast();

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'link') {
      final Object? argument = call.arguments;
      final Uri? uri = argument is String ? Uri.tryParse(argument) : null;
      if (uri != null) {
        _links.add(uri);
      }
    }
    return null;
  }

  @override
  Future<Uri?> initialLink() async {
    try {
      final String? text = await _channel.invokeMethod<String>('initialLink');
      return text == null ? null : Uri.tryParse(text);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<Uri> get links => _links.stream;
}
