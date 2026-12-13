import 'package:flutter_test/flutter_test.dart';
import 'package:manykee/src/vault/password_generator.dart';

void main() {
  test('generated passwords are long and mix every character kind', () {
    for (var i = 0; i < 200; i++) {
      final password = generatePassword();
      expect(password.length, 20);
      expect(password, contains(RegExp('[a-z]')));
      expect(password, contains(RegExp('[A-Z]')));
      expect(password, contains(RegExp('[0-9]')));
      expect(password, contains(RegExp(r'[^a-zA-Z0-9]')));
      expect(password, isNot(contains(RegExp(r'\s'))));
    }
  });

  test('generated passwords differ', () {
    final passwords = <String>{
      for (var i = 0; i < 100; i++) generatePassword(),
    };
    expect(passwords.length, 100);
  });

  test('length can be chosen', () {
    expect(generatePassword(length: 32).length, 32);
  });
}
