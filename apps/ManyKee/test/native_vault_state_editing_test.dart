import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_ui/keepass_ui.dart';
import 'package:manykee/src/state/manykee_vault_state.dart';
import 'package:manykee/src/state/native_vault_state.dart';

void main() {
  test(
    'a KDBX 3.1 vault is only written as KDBX 4 after upgradeToKdbx4',
    () async {
      final sourcePath = _firstExisting(<String>[
        'test-fixtures/test-vault.kdbx',
        '../../test-fixtures/test-vault.kdbx',
      ]);
      final tempDir = await Directory.systemTemp.createTemp('manykee-kdbx3');
      addTearDown(() => tempDir.delete(recursive: true));
      final file = File('${tempDir.path}/test-vault.kdbx');
      await File(sourcePath).copy(file.path);
      final original = await file.readAsBytes();

      final state = NativeVaultState();
      addTearDown(state.dispose);
      await state.unlockFromPath(
        filePath: file.path,
        password: 'hunter2',
        filename: 'test-vault.kdbx',
      );
      expect(state.isLocked, isFalse);
      expect(state.needsKdbx4Upgrade, isTrue);

      await state.createEntry('');
      await expectLater(
        state.saveDatabase(password: 'hunter2'),
        throwsA(anything),
      );
      expect(await file.readAsBytes(), original);
      expect(state.isDirty, isTrue);

      await state.upgradeToKdbx4();
      expect(state.needsKdbx4Upgrade, isFalse);
      await state.saveDatabase(password: 'hunter2');
      expect((await file.readAsBytes()).sublist(8, 12), <int>[0, 0, 4, 0]);
      await state.lock();
      expect(state.needsKdbx4Upgrade, isFalse);

      final reopened = NativeVaultState();
      addTearDown(reopened.dispose);
      await reopened.unlockFromPath(
        filePath: file.path,
        password: 'hunter2',
        filename: 'test-vault.kdbx',
      );
      expect(reopened.isLocked, isFalse);
      expect(reopened.needsKdbx4Upgrade, isFalse);
      await reopened.lock();
    },
  );

  test('Passwords fixture unlocks, edits, saves, and reopens', () async {
    final sourcePath = _firstExisting(<String>[
      'test-fixtures/Passwords.kdbx',
      '../../test-fixtures/Passwords.kdbx',
    ]);
    final tempDir = await Directory.systemTemp.createTemp(
      'manykee-passwords-fixture',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    final tempFile = File('${tempDir.path}/Passwords.kdbx');
    await File(sourcePath).copy(tempFile.path);

    final state = NativeVaultState();
    await state.unlockFromPath(
      filePath: tempFile.path,
      password: 'hunter2',
      filename: 'Passwords.kdbx',
    );

    expect(state.isLocked, isFalse);
    expect(state.groups, isEmpty);
    final entryUuid = await state.createEntry('');
    await state.updateEntry(
      entryUuid,
      const <String, String?>{
        'Title': 'Fixture round trip',
        'Password': 'round-trip-secret',
      },
      protectedFields: const <String>{'Password'},
    );
    await state.saveDatabase(password: 'hunter2');
    await state.lock();
    state.dispose();

    final reopened = NativeVaultState();
    await reopened.unlockFromPath(
      filePath: tempFile.path,
      password: 'hunter2',
      filename: 'Passwords.kdbx',
    );
    expect(
      reopened.entries.any((entry) => entry.title == 'Fixture round trip'),
      isTrue,
    );
    expect(
      await reopened.readEntryField(entryUuid, 'Password'),
      'round-trip-secret',
    );

    await reopened.lock();
    reopened.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('createDatabaseAtPath saves a fresh database and opens it', () async {
    final tempDir = await Directory.systemTemp.createTemp('manykee-created-db');
    final tempFile = File('${tempDir.path}/fresh.kdbx');

    final state = NativeVaultState();
    await state.createDatabaseAtPath(
      filePath: tempFile.path,
      password: 'fresh-pass',
      filename: 'fresh.kdbx',
    );

    expect(await tempFile.exists(), isTrue);
    expect(state.isLocked, isFalse);
    expect(state.lastFilePath, tempFile.path);
    expect(state.lastFilename, 'fresh.kdbx');
    expect(state.groups, isEmpty);
    expect(state.entries, isEmpty);
    expect(state.isDirty, isFalse);

    final entryUuid = await state.createEntry('');
    await state.updateEntry(entryUuid, <String, String?>{
      'Title': 'Created Database Entry',
      'UserName': 'manykee-created',
    });
    await state.saveDatabase(password: 'fresh-pass');

    await state.lock();
    state.dispose();

    final reopened = NativeVaultState();
    await reopened.unlockFromPath(
      filePath: tempFile.path,
      password: 'fresh-pass',
      filename: 'fresh.kdbx',
    );
    expect(
      reopened.entries.any((entry) => entry.title == 'Created Database Entry'),
      isTrue,
    );

    await reopened.lock();
    reopened.dispose();
    await tempDir.delete(recursive: true);
  });

  test('createDatabaseAtPath never publishes an unlocked vault when the first '
      'save fails', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'manykee-create-fails',
    );
    addTearDown(() => tempDir.delete(recursive: true));
    // The parent directory does not exist, so the storage provider's write
    // fails after the database has been created in memory.
    final target = File('${tempDir.path}/missing-dir/fresh.kdbx');

    final state = NativeVaultState();
    addTearDown(state.dispose);
    final observedLocked = <bool>[];
    state.addListener(() => observedLocked.add(state.isLocked));

    await state.createDatabaseAtPath(
      filePath: target.path,
      password: 'fresh-pass',
      filename: 'fresh.kdbx',
    );

    expect(await target.exists(), isFalse);
    expect(state.isLocked, isTrue);
    expect(state.errorCode, 'CREATE_DATABASE_FAILED');
    expect(observedLocked, isNotEmpty);
    expect(
      observedLocked,
      everyElement(isTrue),
      reason: 'listeners must never see the vault unlocked before it saved',
    );
  });

  test('mutations mark dirty and save clears it after persisting to disk', () async {
    final sourcePath = _firstExisting(<String>[
      '../native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../apps/native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_password_argon2id.kdbx',
    ]);
    final tempDir = await Directory.systemTemp.createTemp(
      'manykee-native-state',
    );
    final tempFile = File('${tempDir.path}/state-test.kdbx');
    await File(sourcePath).copy(tempFile.path);

    final state = NativeVaultState();
    await state.unlockFromPath(
      filePath: tempFile.path,
      password: 'demopass',
      filename: 'state-test.kdbx',
    );

    final groupUuid = state.groups.isNotEmpty
        ? state.groups.first.uuid
        : await state.createGroup('', 'State Test Group');
    final entryUuid = await state.createEntry(groupUuid);
    await state.updateEntry(entryUuid, <String, String?>{
      'Title': 'ManyKee Dirty State',
      'UserName': 'manykee-state',
    });

    expect(state.isDirty, isTrue);

    await state.saveDatabase(password: 'demopass');
    expect(state.isDirty, isFalse);

    expect(() => state.saveDatabase(password: ''), throwsA(isA<StateError>()));

    await state.lock();
    state.dispose();

    final reopened = NativeVaultState();
    await reopened.unlockFromPath(
      filePath: tempFile.path,
      password: 'demopass',
      filename: 'state-test.kdbx',
    );

    final persisted = reopened.entries
        .where((entry) => entry.title == 'ManyKee Dirty State')
        .toList();
    expect(persisted, isNotEmpty);

    await reopened.lock();
    reopened.dispose();
    await tempDir.delete(recursive: true);
  });

  test('saveCopyAs writes an alternate file without clearing dirty state', () async {
    final sourcePath = _firstExisting(<String>[
      '../native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../apps/native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_password_argon2id.kdbx',
    ]);
    final tempDir = await Directory.systemTemp.createTemp(
      'manykee-native-copy-state',
    );
    final originalFile = File('${tempDir.path}/original.kdbx');
    final copyFile = File('${tempDir.path}/copy.kdbx');
    await File(sourcePath).copy(originalFile.path);

    final state = NativeVaultState();
    await state.unlockFromPath(
      filePath: originalFile.path,
      password: 'demopass',
      filename: 'original.kdbx',
    );

    final groupUuid = state.groups.isNotEmpty
        ? state.groups.first.uuid
        : await state.createGroup('', 'Copy Test Group');
    final entryUuid = await state.createEntry(groupUuid);
    await state.updateEntry(entryUuid, <String, String?>{
      'Title': 'ManyKee Copy State',
      'UserName': 'manykee-copy',
    });
    expect(state.isDirty, isTrue);

    await state.saveCopyAs(filePath: copyFile.path, password: 'demopass');

    expect(await copyFile.exists(), isTrue);
    expect(state.lastFilePath, originalFile.path);
    expect(state.lastFilename, 'original.kdbx');
    expect(state.isDirty, isTrue);

    await state.lock();
    state.dispose();

    final reopenedCopy = NativeVaultState();
    await reopenedCopy.unlockFromPath(
      filePath: copyFile.path,
      password: 'demopass',
      filename: 'copy.kdbx',
    );

    final copied = reopenedCopy.entries
        .where((entry) => entry.title == 'ManyKee Copy State')
        .toList();
    expect(copied, isNotEmpty);

    await reopenedCopy.lock();
    reopenedCopy.dispose();
    await tempDir.delete(recursive: true);
  });

  test('the first deleted entry shows the new Recycle Bin', () async {
    final tempDir = await Directory.systemTemp.createTemp('manykee-recycle');
    addTearDown(() => tempDir.delete(recursive: true));
    final state = NativeVaultState();
    await state.createDatabaseAtPath(
      filePath: '${tempDir.path}/bin.kdbx',
      password: 'bin-pass',
    );
    final groupUuid = await state.createGroup('', 'Email');
    await state.selectGroup(
      state.groups.firstWhere((group) => group.uuid == groupUuid),
    );
    final entryUuid = await state.createEntry(groupUuid);

    await state.deleteEntry(entryUuid);

    expect(state.groups.map((group) => group.name), contains('Recycle Bin'));
    expect(state.selectedGroup?.uuid, groupUuid);
    expect(state.entries, isEmpty);

    // Deleting from the vault root reloads the root's entries as well.
    await state.selectRoot();
    final rootEntryUuid = await state.createEntry('');
    expect(state.entries.map((entry) => entry.uuid), contains(rootEntryUuid));
    await state.deleteEntry(rootEntryUuid);
    expect(state.selectedGroup, isNull);
    expect(state.entries, isEmpty);

    await state.lock();
    state.dispose();
  });

  test('the Recycle Bin restores, deletes for good and empties', () async {
    final tempDir = await Directory.systemTemp.createTemp('manykee-restore');
    addTearDown(() => tempDir.delete(recursive: true));
    final state = NativeVaultState();
    await state.createDatabaseAtPath(
      filePath: '${tempDir.path}/bin.kdbx',
      password: 'bin-pass',
    );
    expect(state.recycleBinEnabled, isTrue);
    expect(state.recycleBinUuid, isNull);
    final mail = await state.createGroup('', 'Mail');
    final kept = await state.createEntry(mail);
    final gone = await state.createEntry(mail);
    await state.deleteEntry(kept);
    await state.deleteEntry(gone);

    final bin = state.recycleBinUuid;
    expect(bin, isNotNull);
    expect(
      state.groups.singleWhere((group) => group.uuid == bin).name,
      'Recycle Bin',
    );

    await state.selectGroup(state.groups.singleWhere((g) => g.uuid == bin));
    await state.restoreEntry(kept);
    expect(state.entries.map((entry) => entry.uuid), <String>[gone]);
    await state.emptyRecycleBin();
    expect(state.entries, isEmpty);
    expect(state.isDirty, isTrue);

    await state.selectGroup(state.groups.singleWhere((g) => g.uuid == mail));
    expect(state.entries.map((entry) => entry.uuid), <String>[kept]);
    await state.deleteEntryPermanently(kept);
    expect(state.entries, isEmpty);

    await state.lock();
    expect(state.recycleBinUuid, isNull);
    state.dispose();
  });

  test('one save is one version, and versions restore', () async {
    final tempDir = await Directory.systemTemp.createTemp('manykee-history');
    addTearDown(() => tempDir.delete(recursive: true));
    final state = NativeVaultState();
    await state.createDatabaseAtPath(
      filePath: '${tempDir.path}/history.kdbx',
      password: 'history-pass',
    );
    final entryUuid = await state.createEntry('');
    await state.updateEntry(
      entryUuid,
      const <String, String?>{
        'Title': 'Bank',
        'UserName': 'alice',
        'Password': 'first',
      },
      protectedFields: const <String>{'Password'},
    );
    await state.changeEntry(entryUuid, <EntryChange>[
      EntryChange.setField('Password', 'second', protected: true),
      EntryChange.setField('PIN', '1234', protected: true),
      EntryChange.setExpiry(DateTime.utc(2027, 1, 31, 12)),
    ]);
    await state.setAttachment(entryUuid, 'card.txt', 'hello'.codeUnits);

    final history = await state.entryHistory(entryUuid);
    // The first save fills in a blank entry, which keeps no version.
    expect(history.map((version) => version.changed), <List<String>>[
      <String>['card.txt'],
      <String>['Password', 'PIN', 'Expiry'],
    ]);
    expect(history[1].title, 'Bank');
    final fields = await state.readEntryFields(entryUuid);
    expect(entryExpiry(fields), DateTime.utc(2027, 1, 31, 12).toLocal());
    expect(EntryAttachment.listFrom(fields).single.size, 5);
    expect(state.entries.single.expires, DateTime.utc(2027, 1, 31, 12));
    expect(
      await state.readAttachment(entryUuid, 'card.txt'),
      'hello'.codeUnits,
    );

    await state.restoreEntryVersion(entryUuid, history[1].index);
    expect(await state.readEntryField(entryUuid, 'Password'), 'first');
    expect(await state.readEntryField(entryUuid, 'PIN'), isNull);
    final restored = await state.readEntryFields(entryUuid);
    expect(entryExpiry(restored), isNull);
    expect(EntryAttachment.listFrom(restored), isEmpty);
    expect(await state.entryHistory(entryUuid), hasLength(3));

    await state.lock();
    state.dispose();
  });

  test('group create/rename/move/delete round trip', () async {
    final sourcePath = _firstExisting(<String>[
      '../native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../apps/native/integration_test/fixtures/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_password_argon2id.kdbx',
    ]);
    final tempDir = await Directory.systemTemp.createTemp(
      'manykee-native-group-state',
    );
    final tempFile = File('${tempDir.path}/group-test.kdbx');
    await File(sourcePath).copy(tempFile.path);

    final state = NativeVaultState();
    await state.unlockFromPath(
      filePath: tempFile.path,
      password: 'demopass',
      filename: 'group-test.kdbx',
    );

    final topLevelUuid = await state.createGroup('', 'Top Level Group');
    final parentUuid = await state.createGroup(topLevelUuid, 'Parent Group');
    final siblingUuid = await state.createGroup(topLevelUuid, 'Sibling Group');
    final childUuid = await state.createGroup(parentUuid, 'Child Group');
    await state.renameGroup(childUuid, 'Renamed Child');

    final childNames = state.groups
        .expand(_flattenGroups)
        .map((g) => g.name)
        .toList();
    expect(childNames, contains('Renamed Child'));

    await state.moveGroup(childUuid, siblingUuid);
    await state.deleteGroup(childUuid);

    expect(state.isDirty, isTrue);

    await state.lock();
    state.dispose();
    await tempDir.delete(recursive: true);
  });
}

Iterable<VaultGroup> _flattenGroups(VaultGroup group) sync* {
  yield group;
  for (final child in group.children) {
    yield* _flattenGroups(child);
  }
}

String _firstExisting(List<String> candidates) {
  return candidates.firstWhere(
    (path) => File(path).existsSync(),
    orElse: () => throw StateError(
      'No test fixture found for candidates: ${candidates.join(', ')}',
    ),
  );
}
