import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:manykee/src/vault/kdbx_save_path.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('manykee-save-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('adds .kdbx only when it is missing', () {
    expect(kdbxSavePath('/v/backup'), '/v/backup.kdbx');
    expect(kdbxSavePath('/v/backup.KDBX'), '/v/backup.KDBX');
  });

  test('refuses a name that becomes an existing file once .kdbx is added', () {
    File('${dir.path}/backup.kdbx').writeAsStringSync('old vault');
    final selected = '${dir.path}/backup';
    expect(
      kdbxSaveConflict(selected: selected, path: kdbxSavePath(selected)),
      'backup.kdbx already exists. Choose another name.',
    );
  });

  test('leaves replacing a file the save dialog asked about to the dialog', () {
    final path = '${dir.path}/backup.kdbx';
    File(path).writeAsStringSync('old vault');
    expect(kdbxSaveConflict(selected: path, path: path), isNull);
  });

  test('refuses to replace a vault that is open', () {
    final open = '${dir.path}/Personal.kdbx';
    File(open).writeAsStringSync('open vault');
    expect(
      kdbxSaveConflict(selected: open, path: open, openPaths: <String>[open]),
      'Personal.kdbx is a vault you have open. Choose a new file.',
    );
  });

  test('allows a new file', () {
    final selected = '${dir.path}/fresh';
    expect(
      kdbxSaveConflict(selected: selected, path: kdbxSavePath(selected)),
      isNull,
    );
  });
}
