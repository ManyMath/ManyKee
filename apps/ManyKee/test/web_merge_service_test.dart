// Run with `flutter test --platform chrome test/web_merge_service_test.dart`.
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_web/keepass_web.dart';
import 'package:manykee/src/merge/merge_service_web.dart';

class _FakeKeePassWebApi extends KeePassWebApi {
  final opened = <(List<int>, String)>[];
  final closed = <int>[];
  final calls = <String>[];
  int _nextHandle = 1;
  bool disposed = false;

  @override
  Future<void> init() async {}

  @override
  Future<int> openDatabase(
    List<int> dbBytes, {
    required String password,
  }) async {
    if (password != 'correct') {
      throw Exception('invalid credentials or corrupt database');
    }
    opened.add((dbBytes, password));
    return _nextHandle++;
  }

  @override
  Future<void> closeDatabase(int handle) async => closed.add(handle);

  @override
  Future<Map<String, dynamic>> mergeDatabases(int handleA, int handleB) async {
    calls.add('merge $handleA $handleB');
    return <String, dynamic>{
      'entries_added': 2,
      'entries_updated': 1,
      'total_changes': 3,
      'warnings': <dynamic>[],
    };
  }

  @override
  Future<void> upgradeToKdbx4(int handle) async => calls.add('upgrade $handle');

  @override
  Future<List<int>> saveDatabase(
    int handle, {
    required String password,
    List<int>? keyFileBytes,
  }) async {
    calls.add('save $handle $password');
    return const <int>[7, 8, 9];
  }

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late _FakeKeePassWebApi api;
  late List<(Uint8List, String)> downloads;
  late WebMergeService service;

  setUp(() {
    api = _FakeKeePassWebApi();
    downloads = <(Uint8List, String)>[];
    service = WebMergeService(
      api: api,
      download: (bytes, name) async => downloads.add((bytes, name)),
    );
  });

  test('merges B into A from their bytes and downloads a new copy', () async {
    expect(service.savesByDownload, isTrue);
    await service.openA(
      filePath: 'a.kdbx',
      password: 'correct',
      bytes: Uint8List.fromList(<int>[1]),
    );
    expect(service.bothOpen, isFalse);
    await service.openB(
      filePath: 'b.kdbx',
      password: 'correct',
      bytes: Uint8List.fromList(<int>[2]),
    );
    expect(service.bothOpen, isTrue);
    expect(api.opened.map((o) => o.$1), <List<int>>[
      <int>[1],
      <int>[2],
    ]);

    final preview = await service.preview();
    expect(preview.entriesAdded, 2);
    expect(preview.entriesUpdated, 1);
    expect(preview.totalChanges, 3);
    // The preview is the merge; saving does not merge a second time.
    final saved = await service.saveMergedCopy(
      outputPath: 'merged.kdbx',
      outputPassword: 'merged-pass',
    );
    expect(api.calls, <String>['merge 1 2', 'upgrade 1', 'save 1 merged-pass']);
    expect(saved.outputPath, 'merged.kdbx');
    expect(saved.mergeResult.totalChanges, 3);
    expect(downloads.single.$2, 'merged.kdbx');
    expect(downloads.single.$1, <int>[7, 8, 9]);
    expect(service.isSourcePath('a.kdbx'), isFalse);
  });

  test('a failed open of B leaves nothing to merge', () async {
    await service.openA(
      filePath: 'a.kdbx',
      password: 'correct',
      bytes: Uint8List(1),
    );
    await expectLater(
      service.openB(filePath: 'b.kdbx', password: 'wrong', bytes: Uint8List(1)),
      throwsA(anything),
    );
    expect(service.bothOpen, isFalse);
    await expectLater(service.preview(), throwsStateError);
    expect(downloads, isEmpty);
  });

  test('needs the file contents to open a vault', () async {
    await expectLater(
      service.openA(filePath: 'a.kdbx', password: 'correct'),
      throwsArgumentError,
    );
    expect(api.opened, isEmpty);
  });

  test('dispose closes both vaults and the worker', () async {
    await service.openA(
      filePath: 'a.kdbx',
      password: 'correct',
      bytes: Uint8List(1),
    );
    await service.openB(
      filePath: 'b.kdbx',
      password: 'correct',
      bytes: Uint8List(1),
    );
    service.dispose();
    await pumpEventQueue();
    expect(api.closed, <int>[1, 2]);
    expect(api.disposed, isTrue);
  });
}
