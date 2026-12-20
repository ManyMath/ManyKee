import 'dart:io';
import 'dart:typed_data';

import 'package:keepass/keepass.dart';
import 'package:test/test.dart';

void main() {
  late String passwordFixturePath;
  late String keyFileFixturePath;
  late String keyFilePath;
  late String richContentFixturePath;

  setUpAll(() {
    passwordFixturePath = _firstExisting(<String>[
      'test/fixtures/test.kdbx',
      'rust/keepass-rs/tests/resources/test_db_kdbx4_with_password_argon2id.kdbx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_password_argon2id.kdbx',
    ]);
    keyFileFixturePath = _firstExisting(<String>[
      'rust/keepass-rs/tests/resources/test_db_kdbx4_with_keyfile_v2.kdbx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_keyfile_v2.kdbx',
    ]);
    keyFilePath = _firstExisting(<String>[
      'rust/keepass-rs/tests/resources/test_db_kdbx4_with_keyfile_v2.keyx',
      '../../rust/keepass-rs/tests/resources/test_db_kdbx4_with_keyfile_v2.keyx',
    ]);
    richContentFixturePath = _firstExisting(<String>[
      'rust/keepassxc/tests/resources/test_db_kdbx4_richcontent.kdbx',
      '../../rust/keepassxc/tests/resources/test_db_kdbx4_richcontent.kdbx',
    ]);
  });

  test('the worker reports the KDBX version and upgrades 3.1 to 4', () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPath(
      _firstExisting(<String>[
        'rust/keepass-rs/tests/resources/test_db_with_password.kdbx',
        '../../rust/keepass-rs/tests/resources/test_db_with_password.kdbx',
      ]),
      password: 'demopass',
    );
    try {
      expect(await api.kdbxVersion(handle), '3.1');
      await expectLater(
        api.saveDatabase(handle, password: 'demopass'),
        throwsA(anything),
      );
      await api.upgradeToKdbx4(handle);
      expect(await api.kdbxVersion(handle), '4.0');
      final bytes = await api.saveDatabase(handle, password: 'demopass');
      expect(bytes.sublist(8, 12), <int>[0, 0, 4, 0]);
      final reopened = await api.openDatabase(bytes, password: 'demopass');
      expect(await api.kdbxVersion(reopened), '4.0');
      await api.closeDatabase(reopened);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('openFromPath unlocks Argon2 database from the worker isolate',
      () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );

    try {
      expect(handle, greaterThan(0));
      await _expectDatabaseHasContent(api, handle);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('openDatabase from bytes keeps the temp copy until the worker opens it',
      () async {
    final api = KeePassNativeApi();
    final bytes = await File(passwordFixturePath).readAsBytes();
    final handle = await api.openDatabase(bytes, password: 'demopass');

    try {
      expect(handle, greaterThan(0));
      await _expectDatabaseHasContent(api, handle);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('openDatabaseWithKeyFile from bytes opens before temp cleanup',
      () async {
    final api = KeePassNativeApi();
    final dbBytes = await File(keyFileFixturePath).readAsBytes();
    final keyBytes = await File(keyFilePath).readAsBytes();
    final handle = await api.openDatabaseWithKeyFile(
      dbBytes,
      password: 'demopass',
      keyFileBytes: keyBytes,
    );

    try {
      final entries = await _listFirstAvailableEntries(api, handle);
      expect(entries, isNotEmpty);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('calls after dispose() fail fast with StateError instead of hanging',
      () async {
    final api = KeePassNativeApi();
    await api.init();
    await api.dispose();

    const timeout = Duration(seconds: 10);
    await expectLater(
      api.openFromPath(passwordFixturePath, password: 'demopass').timeout(
            timeout,
          ),
      throwsA(isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('dispose'),
      )),
    );
    // createDatabase reports progress first; that must not surface as
    // "Cannot add event after closing".
    await expectLater(
      api.createDatabase().timeout(timeout),
      throwsA(isA<StateError>()),
    );
    // Disposing again is a no-op.
    await api.dispose();
  });

  test('a fresh instance works after another one was disposed', () async {
    final first = KeePassNativeApi();
    final firstHandle = await first.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );
    await first.closeDatabase(firstHandle);
    await first.dispose();

    final second = KeePassNativeApi();
    try {
      final handle = await second.openFromPath(
        passwordFixturePath,
        password: 'demopass',
      );
      try {
        await _expectDatabaseHasContent(second, handle);
      } finally {
        await second.closeDatabase(handle);
      }
    } finally {
      await second.dispose();
    }
  });

  test('openDatabaseWithChallengeResponse is rejected as unsupported natively',
      () async {
    final api = KeePassNativeApi();
    final bytes = await File(passwordFixturePath).readAsBytes();

    try {
      await expectLater(
        api.openDatabaseWithChallengeResponse(
          bytes,
          password: 'demopass',
          challengeResponseHex: '00',
        ),
        throwsA(isA<UnsupportedError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('openFromPathWithYubiKey'),
            contains('openFromPathWithLocalChallenge'),
          ),
        )),
      );
    } finally {
      await api.dispose();
    }
  });

  test('openFromPathWithKeyFile still works after isolate offload', () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPathWithKeyFile(
      keyFileFixturePath,
      password: 'demopass',
      keyFilePath: keyFilePath,
    );

    try {
      final entries = await _listFirstAvailableEntries(api, handle);
      expect(entries, isNotEmpty);

      final fields = await api.readEntryFields(
        handle,
        entries.first['uuid']! as String,
      );
      expect(handle, greaterThan(0));
      expect(fields['Title'], isNotNull);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('closeDatabase then reopenFromPath supports native re-unlock flows',
      () async {
    final api = KeePassNativeApi();
    final firstHandle = await api.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );
    await api.closeDatabase(firstHandle);

    final secondHandle = await api.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );

    try {
      expect(secondHandle, isNot(firstHandle));
      await _expectDatabaseHasContent(api, secondHandle);
    } finally {
      await api.closeDatabase(secondHandle);
      await api.dispose();
    }
  });

  test('entry CRUD and saveDatabase round-trip through the worker isolate',
      () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );

    try {
      final sourceGroupUuid = await _firstWritableGroupUuid(api, handle);
      final targetGroupUuid = await api.createGroup(
        handle,
        sourceGroupUuid,
        'Phase 21 Target',
      );

      final entryUuid = await api.createEntry(handle, sourceGroupUuid);
      await api.setEntryField(handle, entryUuid, 'Title', 'Phase 21 Entry');
      await api.setEntryField(
        handle,
        entryUuid,
        'Password',
        'super-secret',
        isProtected: true,
      );

      final fields = await api.readEntryFields(handle, entryUuid);
      expect(fields['Title'], 'Phase 21 Entry');
      expect(fields['Password'], '');
      expect(fields[EntryPayloadKeys.protected]['Password'], isTrue);

      expect(
        await api.readEntryField(handle, entryUuid, 'Password'),
        'super-secret',
      );
      expect(
        await api.readEntryField(handle, entryUuid, 'NoSuchField'),
        isNull,
      );

      await api.moveEntry(handle, entryUuid, targetGroupUuid);
      final movedEntries = await api.listEntries(handle, targetGroupUuid);
      expect(
        movedEntries.any((entry) => entry['uuid'] == entryUuid),
        isTrue,
      );
      await api.moveEntry(handle, entryUuid, '');
      expect(
        (await api.listEntries(handle, ''))
            .any((entry) => entry['uuid'] == entryUuid),
        isTrue,
      );
      await api.moveEntry(handle, entryUuid, targetGroupUuid);

      final savedBytes = await api.saveDatabase(handle, password: 'demopass');
      final savedFile = await _writeTempDatabase(savedBytes, suffix: '.kdbx');
      final reopenedHandle = await api.openFromPath(
        savedFile.path,
        password: 'demopass',
      );
      try {
        final reopenedEntries =
            await api.listEntries(reopenedHandle, targetGroupUuid);
        expect(
          reopenedEntries.any((entry) => entry['uuid'] == entryUuid),
          isTrue,
        );
        final reopenedFields = await api.readEntryFields(
          reopenedHandle,
          entryUuid,
        );
        expect(reopenedFields['Title'], 'Phase 21 Entry');
        expect(reopenedFields['Password'], '');
        expect(reopenedFields[EntryPayloadKeys.protected]['Password'], isTrue);
        expect(
          await api.readEntryField(reopenedHandle, entryUuid, 'Password'),
          'super-secret',
        );
      } finally {
        await api.closeDatabase(reopenedHandle);
        await savedFile.delete();
      }
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('field changes, history, attachments and expiry run through the worker',
      () async {
    final api = KeePassNativeApi();
    final handle = await api.createDatabase();
    try {
      final entryUuid = await api.createEntry(handle, '');
      await api.applyEntryChanges(handle, entryUuid, <Map<String, Object?>>[
        <String, Object?>{'op': 'set_field', 'name': 'Title', 'value': 'Card'},
        <String, Object?>{
          'op': 'set_field',
          'name': 'PIN',
          'value': '1234',
          'protected': true,
        },
        <String, Object?>{
          'op': 'set_expiry',
          'expires': '2027-03-01T10:00:00Z',
        },
      ]);
      final photo = Uint8List.fromList(List<int>.generate(300, (i) => i % 256));
      await api.setAttachment(handle, entryUuid, 'photo.bin', photo);
      await api.setAttachment(handle, entryUuid, 'empty.txt', const <int>[]);

      final fields = await api.readEntryFields(handle, entryUuid);
      expect(fields['PIN'], '');
      expect(fields[EntryPayloadKeys.protected]['PIN'], isTrue);
      expect(fields[EntryPayloadKeys.expires], '2027-03-01T10:00:00Z');
      expect(
        (fields[EntryPayloadKeys.attachments] as List)
            .map((item) => item['name']),
        <String>['empty.txt', 'photo.bin'],
      );
      final listed = await api.listEntries(handle, '');
      expect(listed.single['expires'], '2027-03-01T10:00:00Z');
      expect(await api.readAttachment(handle, entryUuid, 'photo.bin'), photo);
      expect(await api.readAttachment(handle, entryUuid, 'empty.txt'), isEmpty);
      expect(await api.readAttachment(handle, entryUuid, 'missing'), isNull);

      await expectLater(
        api.applyEntryChanges(handle, entryUuid, <Map<String, Object?>>[
          <String, Object?>{'op': 'remove_field', 'name': 'Password'},
        ]),
        throwsA(isA<KeePassError>().having(
          (error) => error.message,
          'message',
          contains('standard field'),
        )),
      );

      // Filling in the new, blank entry kept no version of it.
      final history = await api.entryHistory(handle, entryUuid);
      expect(history, hasLength(2));
      expect(history.first['changed'], <String>['empty.txt']);
      expect(history.last['changed'], <String>['photo.bin']);
      await api.restoreEntryVersion(handle, entryUuid, 1);
      final restored = await api.readEntryFields(handle, entryUuid);
      expect(restored[EntryPayloadKeys.protected]['PIN'], isTrue);
      expect(restored[EntryPayloadKeys.expires], '2027-03-01T10:00:00Z');
      expect(restored[EntryPayloadKeys.attachments], isEmpty);
      await api.restoreEntryVersion(handle, entryUuid, 0);
      await api.removeAttachment(handle, entryUuid, 'empty.txt');
      expect(await api.entryHistory(handle, entryUuid), hasLength(5));

      final savedBytes = await api.saveDatabase(handle, password: 'demopass');
      final savedFile = await _writeTempDatabase(savedBytes, suffix: '.kdbx');
      final reopened = await api.openFromPath(
        savedFile.path,
        password: 'demopass',
      );
      try {
        final fields = await api.readEntryFields(reopened, entryUuid);
        expect(fields[EntryPayloadKeys.expires], '2027-03-01T10:00:00Z');
        expect(await api.readEntryField(reopened, entryUuid, 'PIN'), '1234');
        expect(
          await api.readAttachment(reopened, entryUuid, 'photo.bin'),
          photo,
        );
        expect(
          await api.readAttachment(reopened, entryUuid, 'empty.txt'),
          isNull,
        );
        expect(await api.entryHistory(reopened, entryUuid), hasLength(5));
      } finally {
        await api.closeDatabase(reopened);
        await savedFile.delete();
      }
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('a custom field can share a name with any of the metadata', () async {
    final api = KeePassNativeApi();
    final handle = await api.createDatabase();
    const names = <String>[
      'expires',
      'attachments',
      'protected',
      'Tags',
      'custom_data',
    ];
    try {
      final entryUuid = await api.createEntry(handle, '');
      await api.applyEntryChanges(handle, entryUuid, <Map<String, Object?>>[
        for (final name in names)
          <String, Object?>{'op': 'set_field', 'name': name, 'value': name},
        <String, Object?>{
          'op': 'set_expiry',
          'expires': '2027-03-01T10:00:00Z',
        },
      ]);

      final fields = await api.readEntryFields(handle, entryUuid);
      for (final name in names) {
        expect(fields[name], name);
      }
      expect(fields[EntryPayloadKeys.expires], '2027-03-01T10:00:00Z');
      expect(fields[EntryPayloadKeys.attachments], isEmpty);
      expect(fields[EntryPayloadKeys.protected]['expires'], isFalse);

      await expectLater(
        api.applyEntryChanges(handle, entryUuid, <Map<String, Object?>>[
          <String, Object?>{
            'op': 'set_field',
            'name': EntryPayloadKeys.expires,
            'value': 'x',
          },
        ]),
        throwsA(isA<KeePassError>()),
      );
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('the Recycle Bin restores, deletes for good and empties', () async {
    final api = KeePassNativeApi();
    final handle = await api.createDatabase();
    try {
      expect(await api.recycleBinInfo(handle), <String, dynamic>{
        'enabled': true,
        'uuid': null,
      });
      final mail = await api.createGroup(handle, '', 'Mail');
      final kept = await api.createEntry(handle, mail);
      final gone = await api.createEntry(handle, mail);
      final old = await api.createGroup(handle, mail, 'Old');

      await api.deleteEntry(handle, kept);
      await api.deleteEntry(handle, gone);
      await api.deleteGroup(handle, old);
      final bin = (await api.recycleBinInfo(handle))['uuid'] as String;
      expect(await api.listEntries(handle, bin), hasLength(2));

      await api.restoreEntry(handle, kept);
      await api.restoreGroup(handle, old);
      expect(
        (await api.listEntries(handle, mail)).map((entry) => entry['uuid']),
        <String>[kept],
      );
      expect(
        (await api.listGroups(handle, mail)).map((group) => group['uuid']),
        <String>[old],
      );

      await api.emptyRecycleBin(handle);
      expect(await api.listEntries(handle, bin), isEmpty);
      await api.deleteEntryPermanently(handle, kept);
      await api.deleteGroupPermanently(handle, old);
      expect(await api.listEntries(handle, mail), isEmpty);
      expect(await api.listGroups(handle, mail), isEmpty);
      expect(await api.listEntries(handle, bin), isEmpty);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test('group CRUD operations run through the worker isolate', () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPath(
      passwordFixturePath,
      password: 'demopass',
    );

    try {
      final parentUuid = await _firstWritableGroupUuid(api, handle);
      final targetUuid =
          await api.createGroup(handle, parentUuid, 'Move Target');
      final groupUuid =
          await api.createGroup(handle, parentUuid, 'Phase 21 Group');

      await api.renameGroup(handle, groupUuid, 'Phase 21 Renamed');
      var groups = await api.listGroups(handle, parentUuid);
      expect(
          groups.any((group) => group['name'] == 'Phase 21 Renamed'), isTrue);

      await api.moveGroup(handle, groupUuid, targetUuid);
      groups = await api.listGroups(handle, targetUuid);
      expect(groups.any((group) => group['uuid'] == groupUuid), isTrue);

      await api.moveGroup(handle, groupUuid, '');
      groups = await api.listGroups(handle, '');
      expect(groups.any((group) => group['uuid'] == groupUuid), isTrue);

      await api.deleteGroup(handle, groupUuid);
      groups = await api.listGroups(handle, '');
      expect(groups.any((group) => group['uuid'] == groupUuid), isFalse);
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test(
      'native list summaries scrub protected fields and full reads include tags',
      () async {
    final api = KeePassNativeApi();
    final handle = await api.openFromPath(
      richContentFixturePath,
      password: 'testpass123',
    );

    try {
      final taggedEntries =
          await _findEntriesByTitle(api, handle, 'TaggedEntry');
      expect(taggedEntries, hasLength(1));
      final taggedUuid = taggedEntries.single['uuid']! as String;
      final fields = await api.readEntryFields(handle, taggedUuid);
      expect(
          fields[EntryPayloadKeys.tags], <String>['work', 'important', '2fa']);
      expect(fields['Password'], '');
      expect(fields[EntryPayloadKeys.protected]['Password'], isTrue);
      expect(await api.readEntryField(handle, taggedUuid, 'Password'),
          'taggedpass');

      final protectedUuid = await api.createEntry(handle, '');
      await api.setEntryField(handle, protectedUuid, 'Title', 'Public title');
      await api.setEntryField(
        handle,
        protectedUuid,
        'UserName',
        'protected-user',
        isProtected: true,
      );
      await api.setEntryField(
        handle,
        protectedUuid,
        'URL',
        'https://private.test',
        isProtected: true,
      );
      await api.setEntryField(
        handle,
        protectedUuid,
        'Password',
        'never-list-this',
        isProtected: true,
      );
      final summary = (await api.listEntries(handle, ''))
          .singleWhere((entry) => entry['uuid'] == protectedUuid);
      expect(summary['username'], '');
      expect(summary['url'], '');
      expect(summary['protected']['UserName'], isTrue);
      expect(summary['protected']['URL'], isTrue);
      expect(summary, isNot(contains('password')));
      expect(summary, isNot(contains('notes')));
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test(
      'saveDatabase preserves composite key databases when keyFileBytes are provided',
      () async {
    final api = KeePassNativeApi();
    final keyFileBytes = await File(keyFilePath).readAsBytes();
    final handle = await api.openFromPathWithKeyFile(
      keyFileFixturePath,
      password: 'demopass',
      keyFilePath: keyFilePath,
    );

    try {
      final sourceGroupUuid = await _firstWritableGroupUuid(api, handle);
      final entryUuid = await api.createEntry(handle, sourceGroupUuid);
      await api.setEntryField(handle, entryUuid, 'Title', 'Composite Save');

      final savedBytes = await api.saveDatabase(
        handle,
        password: 'demopass',
        keyFileBytes: keyFileBytes,
      );
      final savedFile = await _writeTempDatabase(savedBytes, suffix: '.kdbx');
      final reopenedHandle = await api.openFromPathWithKeyFile(
        savedFile.path,
        password: 'demopass',
        keyFilePath: keyFilePath,
      );
      try {
        final entries = await api.listEntries(reopenedHandle, sourceGroupUuid);
        expect(entries.any((entry) => entry['uuid'] == entryUuid), isTrue);
      } finally {
        await api.closeDatabase(reopenedHandle);
        await savedFile.delete();
      }
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });

  test(
      'saveDatabase preserves local-challenge databases through the worker isolate',
      () async {
    final api = KeePassNativeApi();
    final databaseFile = File(
      '${Directory.systemTemp.path}/manykee_test_${DateTime.now().microsecondsSinceEpoch}.kdbx',
    );
    const localChallengeHex = '0123456789abcdef0123456789abcdef01234567';
    final database = Database.create();

    try {
      database.saveWithLocalChallenge(
        databaseFile.path,
        password: 'challenge-pass',
        hexSecret: localChallengeHex,
      );

      final handle = await api.openFromPathWithLocalChallenge(
        databaseFile.path,
        password: 'challenge-pass',
        hexSecret: localChallengeHex,
      );

      try {
        final entryUuid = await api.createEntry(handle, '');
        await api.setEntryField(handle, entryUuid, 'Title', 'Challenge Save');
        final savedBytes = await api.saveDatabase(
          handle,
          password: 'challenge-pass',
          localChallengeHex: localChallengeHex,
        );
        final savedFile = await _writeTempDatabase(
          savedBytes,
          suffix: '.kdbx',
        );
        final reopenedHandle = await api.openFromPathWithLocalChallenge(
          savedFile.path,
          password: 'challenge-pass',
          hexSecret: localChallengeHex,
        );
        try {
          final entries = await api.listEntries(reopenedHandle, '');
          expect(entries.any((entry) => entry['uuid'] == entryUuid), isTrue);
        } finally {
          await api.closeDatabase(reopenedHandle);
          await savedFile.delete();
        }
      } finally {
        await api.closeDatabase(handle);
      }
    } finally {
      database.close();
      await api.dispose();
      if (await databaseFile.exists()) await databaseFile.delete();
    }
  });

  test(
      'saveDatabase preserves keyfile and local-challenge databases through the worker isolate',
      () async {
    final api = KeePassNativeApi();
    final keyFile = await _writeTempDatabase(
      'manykee-combined-keyfile'.codeUnits,
      suffix: '.key',
    );
    final databaseFile = File(
      '${Directory.systemTemp.path}/manykee_test_${DateTime.now().microsecondsSinceEpoch}.kdbx',
    );
    const localChallengeHex = '0123456789abcdef0123456789abcdef01234567';
    final database = Database.create();

    try {
      database.saveWithKeyFileAndLocalChallenge(
        databaseFile.path,
        password: 'combined-pass',
        keyFilePath: keyFile.path,
        hexSecret: localChallengeHex,
      );

      final handle = await api.openFromPathWithKeyFileAndLocalChallenge(
        databaseFile.path,
        password: 'combined-pass',
        keyFilePath: keyFile.path,
        hexSecret: localChallengeHex,
      );

      try {
        final entryUuid = await api.createEntry(handle, '');
        await api.setEntryField(handle, entryUuid, 'Title', 'Combined Save');
        final savedBytes = await api.saveDatabase(
          handle,
          password: 'combined-pass',
          keyFileBytes: await keyFile.readAsBytes(),
          localChallengeHex: localChallengeHex,
        );
        final savedFile = await _writeTempDatabase(
          savedBytes,
          suffix: '.kdbx',
        );
        final reopenedHandle =
            await api.openFromPathWithKeyFileAndLocalChallenge(
          savedFile.path,
          password: 'combined-pass',
          keyFilePath: keyFile.path,
          hexSecret: localChallengeHex,
        );
        try {
          final entries = await api.listEntries(reopenedHandle, '');
          expect(entries.any((entry) => entry['uuid'] == entryUuid), isTrue);
        } finally {
          await api.closeDatabase(reopenedHandle);
          await savedFile.delete();
        }
      } finally {
        await api.closeDatabase(handle);
      }
    } finally {
      database.close();
      await api.dispose();
      if (await databaseFile.exists()) await databaseFile.delete();
      if (await keyFile.exists()) await keyFile.delete();
    }
  });

  test(
      'createDatabase produces an empty database that can be saved and reopened',
      () async {
    final api = KeePassNativeApi();
    final handle = await api.createDatabase();

    try {
      expect(handle, greaterThan(0));
      final groups = await api.listGroups(handle, '');
      expect(groups, isEmpty);

      final entryUuid = await api.createEntry(handle, '');
      await api.setEntryField(handle, entryUuid, 'Title', 'First entry');

      final savedBytes = await api.saveDatabase(handle, password: 'fresh-pw');
      final savedFile = await _writeTempDatabase(savedBytes, suffix: '.kdbx');
      final reopenedHandle = await api.openFromPath(
        savedFile.path,
        password: 'fresh-pw',
      );
      try {
        final entries = await api.listEntries(reopenedHandle, '');
        expect(entries.any((entry) => entry['uuid'] == entryUuid), isTrue);
      } finally {
        await api.closeDatabase(reopenedHandle);
        await savedFile.delete();
      }
    } finally {
      await api.closeDatabase(handle);
      await api.dispose();
    }
  });
}

String _firstExisting(List<String> candidates) {
  return candidates.firstWhere(
    (path) => File(path).existsSync(),
    orElse: () => throw StateError(
      'No test fixture found for candidates: ${candidates.join(', ')}',
    ),
  );
}

Future<void> _expectDatabaseHasContent(KeePassNativeApi api, int handle) async {
  final groups = await api.listGroups(handle, '');
  if (groups.isNotEmpty) {
    return;
  }

  final entries = await api.listEntries(handle, '');
  expect(entries, isNotEmpty);
}

Future<List<Map<String, dynamic>>> _listFirstAvailableEntries(
  KeePassNativeApi api,
  int handle,
) async {
  final rootEntries = await api.listEntries(handle, '');
  if (rootEntries.isNotEmpty) {
    return rootEntries;
  }

  final groups = await api.listGroups(handle, '');
  expect(groups, isNotEmpty);
  return api.listEntries(handle, groups.first['uuid']! as String);
}

Future<List<Map<String, dynamic>>> _findEntriesByTitle(
  KeePassNativeApi api,
  int handle,
  String title, [
  String groupUuid = '',
]) async {
  final matches = (await api.listEntries(handle, groupUuid))
      .where((entry) => entry['title'] == title)
      .toList();
  for (final group in await api.listGroups(handle, groupUuid)) {
    matches.addAll(await _findEntriesByTitle(
      api,
      handle,
      title,
      group['uuid']! as String,
    ));
  }
  return matches;
}

Future<String> _firstWritableGroupUuid(KeePassNativeApi api, int handle) async {
  final groups = await api.listGroups(handle, '');
  if (groups.isEmpty) {
    return '';
  }
  return groups.first['uuid']! as String;
}

Future<File> _writeTempDatabase(List<int> bytes,
    {required String suffix}) async {
  final file = File(
    '${Directory.systemTemp.path}/manykee_test_${DateTime.now().microsecondsSinceEpoch}$suffix',
  );
  await file.writeAsBytes(bytes, flush: true);
  return file;
}
