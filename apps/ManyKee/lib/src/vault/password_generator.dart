import 'dart:math';

const String _lower = 'abcdefghijklmnopqrstuvwxyz';
const String _upper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
const String _digits = '0123456789';
const String _symbols = r'!#$%&()*+,-./:;<=>?@[]^_{|}~';

/// Generates a random password from a cryptographically secure source.
///
/// It has at least one lowercase letter, uppercase letter, digit and symbol,
/// which most sites require. Twenty characters from these 90 give about 130
/// bits.
String generatePassword({int length = 20, Random? random}) {
  const sets = <String>[_lower, _upper, _digits, _symbols];
  assert(length >= sets.length);
  final rng = random ?? Random.secure();
  final all = sets.join();
  final chars = <String>[
    for (final set in sets) set[rng.nextInt(set.length)],
    for (var i = sets.length; i < length; i++) all[rng.nextInt(all.length)],
  ]..shuffle(rng);
  return chars.join();
}
