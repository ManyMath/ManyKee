import 'package:flutter_test/flutter_test.dart';
import 'package:manykee/src/state/unlock_error_mapper.dart';

void main() {
  // Messages as the KeePassXC core reports them.
  const wrongKey = 'Failed to open database: Incorrect key';

  test('a wrong password or key file names both where a key file fits', () {
    final mapped = mapUnlockError(wrongKey);
    expect(mapped.code, 'WRONG_PASSWORD');
    expect(
      mapped.message,
      'Could not unlock the vault. Check the password and key file.',
    );
  });

  test('a wrong password names only the password where no key file fits', () {
    final mapped = mapUnlockError(wrongKey, keyFileAllowed: false);
    expect(mapped.code, 'WRONG_PASSWORD');
    expect(mapped.message, 'Could not unlock the vault. Check the password.');
  });

  test('a file that is not a KeePass database says so', () {
    for (final raw in <String>[
      'Failed to open database: Invalid KDBX identifier',
      'Failed to open database: Unexpected end of file while reading '
          'database version',
    ]) {
      final mapped = mapUnlockError(raw);
      expect(mapped.code, 'NOT_A_DATABASE', reason: raw);
      expect(
        mapped.message,
        'Could not open the file. It is not a KeePass database, or it is '
        'damaged.',
      );
    }
  });

  test('a missing native library says to restart, not reinstall or reload', () {
    final mapped = mapUnlockError('Failed to load native library libkeepassxc');
    expect(mapped.code, 'NATIVE_LIB_MISSING');
    expect(
      mapped.message,
      'Could not start ManyKee. Your vault files are not affected. '
      'Restart ManyKee and try again.',
    );
  });
}
