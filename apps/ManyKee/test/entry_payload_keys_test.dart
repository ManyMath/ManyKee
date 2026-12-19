import 'package:flutter_test/flutter_test.dart';
import 'package:keepass/keepass.dart' as native;
// keepass_web's library imports browser APIs; the keys file does not.
// ignore: implementation_imports
import 'package:keepass_web/src/entry_payload_keys.dart' as web;
import 'package:keepass_ui/keepass_ui.dart' as ui;

void main() {
  test('the three copies of the payload keys agree', () {
    const keys = <(String, String, String)>[
      (
        native.EntryPayloadKeys.protected,
        web.EntryPayloadKeys.protected,
        ui.EntryPayloadKeys.protected,
      ),
      (
        native.EntryPayloadKeys.customData,
        web.EntryPayloadKeys.customData,
        ui.EntryPayloadKeys.customData,
      ),
      (
        native.EntryPayloadKeys.tags,
        web.EntryPayloadKeys.tags,
        ui.EntryPayloadKeys.tags,
      ),
      (
        native.EntryPayloadKeys.expires,
        web.EntryPayloadKeys.expires,
        ui.EntryPayloadKeys.expires,
      ),
      (
        native.EntryPayloadKeys.attachments,
        web.EntryPayloadKeys.attachments,
        ui.EntryPayloadKeys.attachments,
      ),
    ];
    for (final (a, b, c) in keys) {
      expect(b, a);
      expect(c, a);
      expect(ui.EntryPayloadKeys.isMetadata(a), isTrue);
    }
    expect(ui.EntryPayloadKeys.isMetadata('expires'), isFalse);
  });
}
