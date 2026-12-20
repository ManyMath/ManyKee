// Run with `flutter test --platform chrome test/web_vault_state_test.dart`.
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_web/keepass_web.dart';
import 'package:manykee/src/state/web_file_storage_provider.dart';
import 'package:manykee/src/state/web_vault_state.dart';

class _FakeKeePassWebApi extends KeePassWebApi {
  final savedPasswords = <String>[];
  String? openedWith;

  @override
  Future<void> init() async {}

  @override
  Future<int> openDatabase(
    List<int> dbBytes, {
    required String password,
  }) async {
    openedWith = 'password';
    return 1;
  }

  @override
  Future<int> openDatabaseWithKeyFile(
    List<int> dbBytes, {
    required String password,
    required List<int> keyFileBytes,
  }) async {
    openedWith = 'key file';
    return 1;
  }

  @override
  Future<int> openDatabaseWithChallengeResponse(
    List<int> dbBytes, {
    required String password,
    required String challengeResponseHex,
  }) async {
    openedWith = 'challenge-response';
    return 1;
  }

  @override
  Future<void> closeDatabase(int handle) async {}

  List<Map<String, dynamic>> rootGroups = const <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> listGroups(
    int handle,
    String groupUuid,
  ) async => groupUuid.isEmpty ? rootGroups : const <Map<String, dynamic>>[];

  @override
  Future<void> deleteEntry(int handle, String entryUuid) async {
    // Like the core, the first delete creates the Recycle Bin.
    rootGroups = <Map<String, dynamic>>[
      ...rootGroups,
      <String, dynamic>{'uuid': 'bin', 'name': 'Recycle Bin'},
    ];
  }

  @override
  Future<Map<String, dynamic>> recycleBinInfo(
    int handle,
  ) async => <String, dynamic>{
    'enabled': true,
    'uuid': rootGroups.any((group) => group['uuid'] == 'bin') ? 'bin' : null,
  };

  @override
  Future<List<Map<String, dynamic>>> listEntries(
    int handle,
    String groupUuid,
  ) async => const <Map<String, dynamic>>[];

  @override
  Future<String> createEntry(int handle, String groupUuid) async => 'entry-1';

  @override
  Future<List<int>> saveDatabase(
    int handle, {
    required String password,
    List<int>? keyFileBytes,
  }) async {
    savedPasswords.add(password);
    return const <int>[1, 2, 3];
  }

  String version = '4.0';
  int upgrades = 0;

  @override
  Future<String> kdbxVersion(int handle) async => version;

  @override
  Future<void> upgradeToKdbx4(int handle) async {
    upgrades++;
    version = '4.0';
  }

  @override
  Future<int> createDatabase() async {
    createdDatabases++;
    return 9;
  }

  int createdDatabases = 0;

  @override
  Future<void> dispose() async {}
}

class _RecordingStorage extends WebFileStorageProvider {
  final savedNames = <String>[];

  @override
  Future<void> save(Uint8List bytes, {required String name}) async {
    savedNames.add(name);
  }
}

Matcher get _unsupportedOnWeb => throwsA(
  isA<UnsupportedError>().having(
    (e) => e.message,
    'message',
    contains('YubiKey-protected vaults is not supported on web'),
  ),
);

void main() {
  late _FakeKeePassWebApi api;
  late _RecordingStorage storage;
  late WebVaultState state;

  setUp(() {
    api = _FakeKeePassWebApi();
    storage = _RecordingStorage();
    state = WebVaultState(api: api, storageProvider: storage);
  });

  tearDown(() => state.dispose());

  Future<void> unlockWithChallengeResponse() => state.unlock(
    dbBytes: Uint8List(4),
    password: 'demopass',
    challengeResponseHex: 'ab' * 20,
    filename: 'yubikey.kdbx',
  );

  test('refuses to save a vault unlocked with a challenge-response', () async {
    await unlockWithChallengeResponse();
    expect(api.openedWith, 'challenge-response');
    await state.createEntry('');
    expect(state.isDirty, isTrue);

    await expectLater(
      state.saveDatabase(password: 'demopass'),
      _unsupportedOnWeb,
    );
    expect(api.savedPasswords, isEmpty);
    expect(storage.savedNames, isEmpty);
    expect(state.isDirty, isTrue);
  });

  test('refuses to save a copy of a challenge-response vault', () async {
    await unlockWithChallengeResponse();

    await expectLater(
      state.saveCopyAs(filePath: 'copy.kdbx', password: 'demopass'),
      _unsupportedOnWeb,
    );
    expect(api.savedPasswords, isEmpty);
    expect(storage.savedNames, isEmpty);
  });

  test('saves a password-only vault', () async {
    await state.unlock(
      dbBytes: Uint8List(4),
      password: 'demopass',
      filename: 'plain.kdbx',
    );
    await state.createEntry('');

    await state.saveDatabase(password: 'demopass');
    expect(api.savedPasswords, <String>['demopass']);
    expect(storage.savedNames, <String>['plain.kdbx']);
    expect(state.isDirty, isFalse);
  });

  test('a KDBX 3.1 vault says it needs the upgrade until it gets it', () async {
    api.version = '3.1';
    await state.unlock(
      dbBytes: Uint8List(4),
      password: 'demopass',
      filename: 'old.kdbx',
    );
    expect(state.needsKdbx4Upgrade, isTrue);
    expect(api.upgrades, 0);

    await state.upgradeToKdbx4();
    expect(api.upgrades, 1);
    expect(state.needsKdbx4Upgrade, isFalse);

    await state.lock();
    api.version = '4.0';
    await state.unlock(password: 'demopass', filename: 'new.kdbx');
    expect(state.needsKdbx4Upgrade, isFalse);
  });

  test('the first deleted entry shows the new Recycle Bin', () async {
    await state.unlock(
      dbBytes: Uint8List(4),
      password: 'demopass',
      filename: 'plain.kdbx',
    );
    expect(state.groups, isEmpty);

    await state.deleteEntry('entry-1');

    expect(state.groups.map((group) => group.name), <String>['Recycle Bin']);
    expect(state.recycleBinUuid, 'bin');
  });

  test('a key file vault asks for the key file again after locking', () async {
    await state.unlock(
      dbBytes: Uint8List(4),
      password: 'demopass',
      keyFileBytes: Uint8List.fromList(<int>[7, 7]),
      filename: 'keyed.kdbx',
    );
    expect(api.openedWith, 'key file');
    await state.lock();
    expect(state.reunlockNeedsKeyFile, isTrue);

    await state.unlock(
      password: 'demopass',
      keyFileBytes: Uint8List.fromList(<int>[7, 7]),
      filename: 'keyed.kdbx',
    );
    expect(state.isLocked, isFalse);
    expect(api.openedWith, 'key file');

    state.openDifferentFile();
    expect(state.reunlockNeedsKeyFile, isFalse);
  });

  test('creating a database downloads it and opens it', () async {
    expect(state.supportsDatabaseCreation, isTrue);
    await state.createDatabaseAtPath(
      filePath: 'NewVault.kdbx',
      password: 'fresh-pass',
    );

    expect(state.errorCode, isNull);
    expect(api.createdDatabases, 1);
    expect(api.savedPasswords, <String>['fresh-pass']);
    expect(storage.savedNames, <String>['NewVault.kdbx']);
    expect(state.isLocked, isFalse);
    expect(state.isDirty, isFalse);

    // The saved bytes are kept, so the new vault can be unlocked again.
    await state.lock();
    await state.unlock(password: 'fresh-pass', filename: 'NewVault.kdbx');
    expect(state.isLocked, isFalse);
  });

  test('creating a database needs a password', () async {
    await state.createDatabaseAtPath(filePath: 'NewVault.kdbx', password: '');
    expect(state.errorCode, 'MISSING_PASSWORD');
    expect(api.createdDatabases, 0);
    expect(storage.savedNames, isEmpty);
  });

  test('a later password-only unlock re-enables saving', () async {
    await unlockWithChallengeResponse();
    await state.lock();
    await state.unlock(password: 'demopass', filename: 'yubikey.kdbx');
    expect(api.openedWith, 'password');

    await state.saveDatabase(password: 'demopass');
    expect(api.savedPasswords, <String>['demopass']);
  });
}
