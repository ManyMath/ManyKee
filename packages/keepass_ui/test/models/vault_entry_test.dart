import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_ui/keepass_ui.dart';

void main() {
  test('reads the expiry from a list summary', () {
    final entry = VaultEntry.fromMap(<String, dynamic>{
      'uuid': 'a',
      'title': 'Card',
      'expires': '2027-01-31T12:00:00Z',
    });

    expect(entry.expires, DateTime.utc(2027, 1, 31, 12));
    expect(entry.isExpiredAt(DateTime.utc(2027, 1, 31, 11, 59)), isFalse);
    expect(entry.isExpiredAt(DateTime.utc(2027, 1, 31, 12)), isTrue);
  });

  test('an entry without an expiry never expires', () {
    final entry = VaultEntry.fromMap(<String, dynamic>{'uuid': 'b'});

    expect(entry.expires, isNull);
    expect(entry.isExpiredAt(DateTime.utc(3000)), isFalse);
  });
}
