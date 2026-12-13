import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/default_browser.dart';
import 'package:tahorbrowser/platform/android/android_default_browser.dart';
import 'package:tahorbrowser/platform/common/method_channel_incoming_links.dart';
import 'package:tahorbrowser/platform/ios/ios_default_browser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the links channel', () {
    const MethodChannel channel = MethodChannel('tahorbrowser/links');
    late MethodChannelIncomingLinks links;

    void answer(Future<Object?>? Function(MethodCall call) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, handler);
    }

    Future<void> fromNative(String method, Object? argument) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall(method, argument)),
            (_) {},
          );
    }

    setUp(() => links = MethodChannelIncomingLinks(channel));

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('asks the native side for the link the app started with', () async {
      answer((MethodCall call) async {
        expect(call.method, 'initialLink');
        return 'https://example.com/start';
      });
      expect(await links.initialLink(), Uri.parse('https://example.com/start'));
    });

    test('no start link, an error, or no native side is no link', () async {
      answer((MethodCall call) async => null);
      expect(await links.initialLink(), isNull);
      answer((MethodCall call) async => throw PlatformException(code: 'x'));
      expect(await links.initialLink(), isNull);
      answer((MethodCall call) async => throw MissingPluginException());
      expect(await links.initialLink(), isNull);
    });

    test('a link from the native side reaches the stream', () async {
      final List<Uri> seen = <Uri>[];
      links.links.listen(seen.add);
      await fromNative('link', 'https://example.com/later');
      await fromNative('link', 42);
      await fromNative('other', 'https://example.com/ignored');
      await Future<void>.delayed(Duration.zero);
      expect(seen, <Uri>[Uri.parse('https://example.com/later')]);
    });
  });

  group('the default browser', () {
    const MethodChannel channel = MethodChannel('tahorbrowser/default_browser');

    void answer(Future<Object?>? Function(MethodCall call) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, handler);
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('Android maps what the native side says', () async {
      final AndroidDefaultBrowser browser = AndroidDefaultBrowser(channel);
      expect(browser.isSupported, isTrue);
      answer((MethodCall call) async {
        expect(call.method, 'request');
        return 'asked';
      });
      expect(await browser.requestDefault(), DefaultBrowserOutcome.askedSystem);
      answer((MethodCall call) async => 'already');
      expect(
        await browser.requestDefault(),
        DefaultBrowserOutcome.alreadyDefault,
      );
      answer((MethodCall call) async => 'failed');
      expect(await browser.requestDefault(), DefaultBrowserOutcome.failed);
      answer((MethodCall call) async => throw PlatformException(code: 'x'));
      expect(await browser.requestDefault(), DefaultBrowserOutcome.failed);
      answer((MethodCall call) async => throw MissingPluginException());
      expect(await browser.requestDefault(), DefaultBrowserOutcome.failed);
    });

    test('iPhone offers nothing until the entitlement is granted', () async {
      const IosDefaultBrowser browser = IosDefaultBrowser(
        entitlementGranted: false,
      );
      expect(browser.isSupported, isFalse);
      expect(await browser.requestDefault(), DefaultBrowserOutcome.failed);
      expect(
        const IosDefaultBrowser(entitlementGranted: true).isSupported,
        isTrue,
      );
    });
  });
}
