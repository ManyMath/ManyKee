import 'package:flutter_test/flutter_test.dart';
import 'package:manykee/src/vault/vault_page.dart';

void main() {
  test('a failed action names the action, not the engine error', () {
    expect(
      actionErrorMessage(
        'move the entry',
        Exception('KeePassWebError(MOVE_ERROR): Group not found: 1234-abcd'),
      ),
      'Could not move the entry.',
    );
  });

  test('a disabled Recycle Bin is explained', () {
    final message = actionErrorMessage(
      'delete the entry',
      Exception('KeePassError(-11): Recycle bin is not enabled'),
    );
    expect(message, startsWith('Could not delete the entry. The Recycle Bin'));
    expect(message, isNot(contains('KeePassError')));
  });

  test('messages the app wrote for people are kept', () {
    expect(
      actionErrorMessage(
        'save the changes',
        UnsupportedError(
          'Saving YubiKey-protected databases is not supported on web yet.',
        ),
      ),
      'Could not save the changes. Saving YubiKey-protected databases is not '
      'supported on web yet.',
    );
  });
}
