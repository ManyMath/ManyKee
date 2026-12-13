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
    expect(normalized['protected']['Password'], isTrue);
    expect(normalized['custom_data'], isNot(contains('otp')));
    expect(normalized['Tags'], <String>['work', 'favorite', 'personal', '2fa']);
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

    expect(normalized['expires'], '2027-01-31T12:00:00Z');
    expect(normalized['attachments'], <Map<String, dynamic>>[
      <String, dynamic>{'name': 'scan.pdf', 'size': 2048},
    ]);

    final bare = normalizeEntryFieldsPayload(<String, dynamic>{
      'fields': <String, dynamic>{'Title': 'Plain'},
    });
    expect(bare['expires'], isNull);
    expect(bare['attachments'], isEmpty);
  });
}
