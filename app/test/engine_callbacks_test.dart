import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/platform/android/android_browser_engine.dart';
import 'package:tahorbrowser/platform/common/inappwebview_engine_base.dart';

import 'inappwebview_engine_test.dart' show FakeLauncher;

void main() {
  group('which permissions a resource request is for', () {
    test('camera and microphone map to their kinds', () {
      expect(
        permissionKindsFor(<PermissionResourceType>[
          PermissionResourceType.CAMERA,
          PermissionResourceType.MICROPHONE,
        ]),
        <SitePermissionKind>[
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        ],
      );
    });

    test('the iPhone combined request is both, once each', () {
      expect(
        permissionKindsFor(<PermissionResourceType>[
          PermissionResourceType.CAMERA_AND_MICROPHONE,
          PermissionResourceType.CAMERA,
        ]),
        <SitePermissionKind>[
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        ],
      );
    });

    test('everything else is never offered', () {
      expect(
        permissionKindsFor(<PermissionResourceType>[
          PermissionResourceType.PROTECTED_MEDIA_ID,
          PermissionResourceType.MIDI_SYSEX,
          PermissionResourceType.GEOLOCATION,
          PermissionResourceType.NOTIFICATIONS,
        ]),
        isEmpty,
      );
    });
  });

  group('the answer to a resource request', () {
    final List<PermissionResourceType> both = <PermissionResourceType>[
      PermissionResourceType.CAMERA,
      PermissionResourceType.MICROPHONE,
    ];

    test('both allowed grants both', () {
      final PermissionResponse r = permissionResponseFor(
        both,
        <SitePermissionKind>{
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        },
      );
      expect(r.action, PermissionResponseAction.GRANT);
      expect(r.resources, both);
    });

    test('only the allowed one is granted on Android', () {
      final PermissionResponse r = permissionResponseFor(
        both,
        <SitePermissionKind>{SitePermissionKind.microphone},
      );
      expect(r.action, PermissionResponseAction.GRANT);
      expect(r.resources, <PermissionResourceType>[
        PermissionResourceType.MICROPHONE,
      ]);
    });

    test('nothing allowed is a denial', () {
      final PermissionResponse r = permissionResponseFor(
        both,
        const <SitePermissionKind>{},
      );
      expect(r.action, PermissionResponseAction.DENY);
      expect(r.resources, isEmpty);
    });

    test('protected media is granted without asking about it', () {
      final PermissionResponse r = permissionResponseFor(
        <PermissionResourceType>[PermissionResourceType.PROTECTED_MEDIA_ID],
        const <SitePermissionKind>{},
      );
      expect(r.action, PermissionResponseAction.GRANT);
      expect(r.resources, <PermissionResourceType>[
        PermissionResourceType.PROTECTED_MEDIA_ID,
      ]);
    });

    test('a resource the app does not offer is never granted', () {
      final PermissionResponse r = permissionResponseFor(
        <PermissionResourceType>[
          PermissionResourceType.MIDI_SYSEX,
          PermissionResourceType.CAMERA,
        ],
        <SitePermissionKind>{
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        },
      );
      expect(r.resources, <PermissionResourceType>[
        PermissionResourceType.CAMERA,
      ]);
    });

    test('the iPhone combined request needs both', () {
      final List<PermissionResourceType> combined = <PermissionResourceType>[
        PermissionResourceType.CAMERA_AND_MICROPHONE,
      ];
      expect(
        permissionResponseFor(combined, <SitePermissionKind>{
          SitePermissionKind.camera,
        }).action,
        PermissionResponseAction.DENY,
      );
      expect(
        permissionResponseFor(combined, <SitePermissionKind>{
          SitePermissionKind.camera,
          SitePermissionKind.microphone,
        }).action,
        PermissionResponseAction.GRANT,
      );
    });
  });

  group('window requests', () {
    CreateWindowAction create({bool? gesture, String? url}) =>
        CreateWindowAction(
          windowId: 12,
          request: URLRequest(url: url == null ? null : WebUri(url)),
          isForMainFrame: true,
          hasGesture: gesture,
        );

    test('the window id, address and tab are carried over', () {
      final NewWindowRequest r = newWindowRequestFor(
        't1',
        create(gesture: true, url: 'https://example.com/x'),
      );
      expect(r.openerTabId, 't1');
      expect(r.windowId, 12);
      expect(r.url, Uri.parse('https://example.com/x'));
      expect(r.hasGesture, isTrue);
    });

    test('Android saying there was no tap is a refusal', () {
      expect(
        newWindowRequestFor('t1', create(gesture: false)).hasGesture,
        isFalse,
      );
    });

    test('iOS says nothing about a tap and is not refused for it', () {
      expect(newWindowRequestFor('t1', create()).hasGesture, isTrue);
    });

    test('a script that opens a blank window has no address yet', () {
      expect(newWindowRequestFor('t1', create(gesture: true)).url, isNull);
    });
  });

  group('certificate errors', () {
    ServerTrustChallenge challenge({
      String host = 'bad.example',
      String? protocol = 'https',
      int? port = 443,
      String? message,
    }) => ServerTrustChallenge(
      protectionSpace: URLProtectionSpace(
        host: host,
        protocol: protocol,
        port: port,
        sslError: message == null ? null : SslError(message: message),
      ),
    );

    test('the address is the host without the default port', () {
      expect(
        certificateUrl(challenge()),
        Uri(scheme: 'https', host: 'bad.example'),
      );
    });

    test('another port is kept', () {
      expect(certificateUrl(challenge(port: 8443)).port, 8443);
    });

    test('a missing protocol is https', () {
      expect(certificateUrl(challenge(protocol: null)).scheme, 'https');
    });

    test('the detail is the error text, else the host', () {
      expect(certificateDetail(challenge(message: 'expired')), 'expired');
      expect(certificateDetail(challenge()), 'bad.example');
    });
  });

  group('the engine without a host', () {
    test('the web view is told to report a lost renderer', () {
      final AndroidBrowserEngine engine = AndroidBrowserEngine(
        launcher: FakeLauncher(),
      );
      expect(
        engine
            .settingsFor(const TabViewConfig(tabId: 't'))
            .useOnRenderProcessGone,
        isTrue,
      );
    });

    test('a window is built as the window a page asked for', () {
      const TabViewConfig window = TabViewConfig(tabId: 't', windowId: 5);
      expect(window.windowId, 5);
      expect(const TabViewConfig(tabId: 't').windowId, isNull);
    });
  });
}
