import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepass/keepass.dart';
import 'package:manykee/src/merge/merge_service.dart';

void main() {
  test(
    'merging a KDBX 3.1 vault writes a KDBX 4 copy and leaves both sources',
    () async {
      String fixture(String name) => <String>[
        'test-fixtures/$name',
        '../../test-fixtures/$name',
      ].firstWhere((path) => File(path).existsSync());
      final dir = await Directory.systemTemp.createTemp('manykee-merge-kdbx3');
      addTearDown(() => dir.delete(recursive: true));
      final pathA = '${dir.path}/test-vault.kdbx';
      final pathB = '${dir.path}/Passwords.kdbx';
      await File(fixture('test-vault.kdbx')).copy(pathA);
      await File(fixture('Passwords.kdbx')).copy(pathB);
      final beforeA = await File(pathA).readAsBytes();
      final beforeB = await File(pathB).readAsBytes();

      final service = createMergeService();
      addTearDown(service.dispose);
      await service.openA(filePath: pathA, password: 'hunter2');
      await service.openB(filePath: pathB, password: 'hunter2');
      final out = '${dir.path}/merged.kdbx';
      await service.saveMergedCopy(
        outputPath: out,
        outputPassword: 'merged-pass',
      );

      expect((await File(out).readAsBytes()).sublist(8, 12), <int>[0, 0, 4, 0]);
      expect(await File(pathA).readAsBytes(), beforeA);
      expect(await File(pathB).readAsBytes(), beforeB);
      final merged = Database.open(out, password: 'merged-pass');
      addTearDown(merged.close);
      expect(merged.kdbxVersion, '4.0');
    },
  );
}
