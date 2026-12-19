import 'package:keepass_web/src/entry_payload_keys.dart';
import 'package:keepass_web/src/entry_payload.dart';
import 'package:test/test.dart';

void main() {
  test('entry payload normalization preserves tags and protection metadata',
      () {
    final normalized = normalizeEntryFieldsPayload(<String, dynamic>{
      'fields': <String, dynamic>{
        'Title': 'Tagged entry',
        'Password': '',
      },
      'custom_data': <String, dynamic>{'otp': 'otpauth://totp/example'},
      'protected': <String, dynamic>{'Title': false, 'Password': true},
      'tags': <dynamic>['work,favorite', 'personal;2fa'],
    });

    expect(normalized['Title'], 'Tagged entry');
    expect(normalized['Password'], '');
    expect(normalized[EntryPayloadKeys.protected]['Password'], isTrue);
    expect(normalized[EntryPayloadKeys.customData], isNot(contains('otp')));
    expect(normalized[EntryPayloadKeys.tags], <String>['work', 'favorite', 'personal', '2fa']);
  });

  test('entry payload normalization carries expiry and attachments', () {
    final normalized = normalizeEntryFieldsPayload(<String, dynamic>{
      'fields': <String, dynamic>{'Title': 'Card'},
      'protected': <String, dynamic>{'Title': false},
      'tags': <dynamic>[],
      'expires': '2027-01-31T12:00:00Z',
      'attachments': <dynamic>[
        <String, dynamic>{'name': 'scan.pdf', 'size': 2048.0},
      ],
    });

    expect(normalized[EntryPayloadKeys.expires], '2027-01-31T12:00:00Z');
    expect(normalized[EntryPayloadKeys.attachments], <Map<String, dynamic>>[
      <String, dynamic>{'name': 'scan.pdf', 'size': 2048},
    ]);

    final bare = normalizeEntryFieldsPayload(<String, dynamic>{
      'fields': <String, dynamic>{'Title': 'Plain'},
    });
    expect(bare[EntryPayloadKeys.expires], isNull);
    expect(bare[EntryPayloadKeys.attachments], isEmpty);
  });

  test('a field can share a name with any of the metadata', () {
    final normalized = normalizeEntryFieldsPayload(<String, dynamic>{
      'fields': <String, dynamic>{
        'expires': 'field',
        'attachments': 'field',
        'protected': 'field',
        'Tags': 'field',
        'custom_data': 'field',
        '\u0001expires': 'cannot come from a KDBX file',
      },
      'protected': <String, dynamic>{'expires': false},
      'expires': '2027-01-31T12:00:00Z',
    });

    for (final name in <String>[
      'expires',
      'attachments',
      'protected',
      'Tags',
      'custom_data',
    ]) {
      expect(normalized[name], 'field', reason: name);
    }
    expect(normalized[EntryPayloadKeys.expires], '2027-01-31T12:00:00Z');
    expect(normalized[EntryPayloadKeys.protected], <String, dynamic>{
      'expires': false,
    });
  });
}
