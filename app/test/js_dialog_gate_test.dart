import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/utils/js_dialog_gate.dart';

void main() {
  group('JsDialogGate', () {
    test('the first two dialogs carry no question', () {
      final JsDialogGate gate = JsDialogGate();
      expect(gate.offersPrevent('t1'), isFalse);
      gate.recordShown('t1');
      expect(gate.offersPrevent('t1'), isFalse);
      gate.recordShown('t1');
      expect(gate.offersPrevent('t1'), isTrue);
    });

    test('suppressing stops further dialogs from that page only', () {
      final JsDialogGate gate = JsDialogGate()..suppress('t1');
      expect(gate.isSuppressed('t1'), isTrue);
      expect(gate.isSuppressed('t2'), isFalse);
    });

    test('a new page starts the count again and lifts the block', () {
      final JsDialogGate gate = JsDialogGate()
        ..recordShown('t1')
        ..recordShown('t1')
        ..suppress('t1')
        ..reset('t1');
      expect(gate.isSuppressed('t1'), isFalse);
      expect(gate.offersPrevent('t1'), isFalse);
    });

    test('the number of free dialogs can be chosen', () {
      final JsDialogGate gate = JsDialogGate(freeDialogs: 0);
      expect(gate.offersPrevent('t1'), isTrue);
    });
  });

  group('permissions by kind', () {
    final SiteSetting base = SiteSetting.defaultsFor('example.com');

    test('each kind reads its own answer', () {
      final SiteSetting s = base.copyWith(
        camera: SitePermission.allow,
        microphone: SitePermission.deny,
      );
      expect(s.permissionFor(SitePermissionKind.camera), SitePermission.allow);
      expect(
        s.permissionFor(SitePermissionKind.microphone),
        SitePermission.deny,
      );
      expect(s.permissionFor(SitePermissionKind.location), SitePermission.ask);
    });

    test('setting one leaves the others alone', () {
      final SiteSetting s = base.withPermission(
        SitePermissionKind.location,
        SitePermission.deny,
      );
      expect(s.location, SitePermission.deny);
      expect(s.camera, SitePermission.ask);
      expect(s.microphone, SitePermission.ask);
      expect(s.isDefault, isFalse);
    });
  });
}
