import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_ui/keepass_ui.dart' show VaultEntry, VaultGroup;
import 'package:manyui/manyui.dart';
import 'package:manykee/src/state/entry_change.dart';
import 'package:manykee/src/vault/entry_history_dialog.dart'
    show formatLocalTime;

import 'unlock_page_test.dart' show FakeVaultState, appWith;

void main() {
  testWidgets(
    'vault page exposes a merge-databases entry point once unlocked',
    (tester) async {
      final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
      await tester.pumpWidget(appWith(state));

      await tester.tap(find.byType(MTextField));
      await tester.pump();
      await tester.enterText(find.byType(EditableText), 'correct');
      await tester.pump();
      await tester.tap(find.text('Unlock'));
      await tester.pump();
      await tester.pump();

      expect(state.isLocked, isFalse);
      await _openVaultActions(tester);
      expect(find.text('Merge vaults…'), findsOneWidget);

      final button = tester.widget<MButton>(
        find.ancestor(
          of: find.text('Merge vaults…'),
          matching: find.byType(MButton),
        ),
      );
      expect(
        button.onPressed,
        isNotNull,
        reason:
            'the button must be enabled once a vault with a known '
            'file path is open, not left disabled',
      );
    },
  );

  testWidgets('an open vault is not announced as locked', (tester) async {
    final handle = tester.ensureSemantics();
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await tester.pumpWidget(appWith(state));

    await tester.tap(find.byType(MTextField));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'correct');
    await tester.pump();
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump();

    expect(state.isLocked, isFalse);
    expect(find.text('Lock'), findsOneWidget);
    // The lock glyph beside the Lock button's label carries the design
    // system's default description, "Locked".
    expect(find.bySemanticsLabel(RegExp('Locked')), findsNothing);
    handle.dispose();
  });

  testWidgets('merge is hidden when the platform workflow is unsupported', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      mergeSupported: false,
    );
    await _unlockVault(tester, state);
    await _openVaultActions(tester);

    expect(find.text('Merge vaults…'), findsNothing);
    expect(find.text('Save a copy…'), findsOneWidget);
  });

  testWidgets('dirty vault exposes save controls and saves with password', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);

    state.makeDirty();
    await tester.pump();

    expect(find.text('Unsaved · auto-lock paused'), findsOneWidget);
    expect(find.widgetWithText(MButton, 'Save changes'), findsOneWidget);
    expect(find.bySemanticsLabel('Vault actions'), findsWidgets);

    await tester.tap(find.widgetWithText(MButton, 'Save changes'));
    await tester.pump();

    final passwordField = find.descendant(
      of: find.byType(MDialog),
      matching: find.byType(EditableText),
    );
    expect(passwordField, findsOneWidget);

    await tester.enterText(passwordField, 'save-pass');
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byType(MDialog), matching: find.text('Save')),
    );
    await tester.pump();
    await tester.pump();

    expect(state.savedPasswords, <String>['save-pass']);
    expect(state.isDirty, isFalse);
    expect(state.isLocked, isFalse);
    expect(find.text('Unsaved · auto-lock paused'), findsNothing);
  });

  group('a KDBX 3.1 vault', () {
    const notice =
        'Saving will update this vault to KDBX 4, which KeePassXC 2.4 and '
        'later open. Older KeePass apps may not.';
    Finder dialogButton(String label) => find.descendant(
      of: find.byType(MDialog),
      matching: find.widgetWithText(MButton, label),
    );

    Future<void> enterPasswordAndSave(WidgetTester tester, String pw) async {
      await tester.enterText(
        find.descendant(
          of: find.byType(MDialog),
          matching: find.byType(EditableText),
        ),
        pw,
      );
      await tester.pump();
      await tester.tap(dialogButton('Save'));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('Cancel on the notice writes nothing', (tester) async {
      final state = FakeVaultState(
        initialFilePath: '/tmp/old.kdbx',
        kdbx3: true,
      );
      await _unlockVault(tester, state);
      state.makeDirty();
      await tester.pump();

      await tester.tap(find.widgetWithText(MButton, 'Save changes'));
      await tester.pump();
      expect(find.text("Update '/tmp/old.kdbx' to KDBX 4?"), findsWidgets);
      expect(find.text(notice), findsOneWidget);
      expect(dialogButton('Cancel'), findsOneWidget);
      expect(dialogButton('Save'), findsOneWidget);

      await tester.tap(dialogButton('Cancel'));
      await tester.pump();
      await tester.pump();

      expect(find.byType(MDialog), findsNothing);
      expect(state.kdbx4Upgrades, 0);
      expect(state.needsKdbx4Upgrade, isTrue);
      expect(state.savedPasswords, isEmpty);
      expect(state.isDirty, isTrue);
    });

    testWidgets('Save upgrades, saves, and does not ask again', (tester) async {
      final state = FakeVaultState(
        initialFilePath: '/tmp/old.kdbx',
        kdbx3: true,
      );
      await _unlockVault(tester, state);
      state.makeDirty();
      await tester.pump();

      await tester.tap(find.widgetWithText(MButton, 'Save changes'));
      await tester.pump();
      await tester.tap(dialogButton('Save'));
      await tester.pump();
      await tester.pump();
      // The upgrade waits for the password, so cancelling here still
      // changes nothing.
      expect(state.kdbx4Upgrades, 0);
      await enterPasswordAndSave(tester, 'save-pass');

      expect(state.kdbx4Upgrades, 1);
      expect(state.savedPasswords, <String>['save-pass']);
      expect(state.isDirty, isFalse);

      state.makeDirty();
      await tester.pump();
      await tester.tap(find.widgetWithText(MButton, 'Save changes'));
      await tester.pump();
      expect(find.text(notice), findsNothing);
      await enterPasswordAndSave(tester, 'again');
      expect(state.savedPasswords, <String>['save-pass', 'again']);
      expect(state.kdbx4Upgrades, 1);
    });

    testWidgets('saving before locking shows the notice first', (tester) async {
      final state = FakeVaultState(
        initialFilePath: '/tmp/old.kdbx',
        kdbx3: true,
      );
      await _unlockVault(tester, state);
      state.makeDirty();
      await tester.pump();

      await tester.tap(find.widgetWithText(MButton, 'Lock'));
      await tester.pump();
      await tester.tap(dialogButton('Save'));
      await tester.pump();
      await tester.pump();
      expect(find.text(notice), findsOneWidget);
      await tester.tap(dialogButton('Cancel'));
      await tester.pump();
      await tester.pump();

      expect(state.savedPasswords, isEmpty);
      expect(state.kdbx4Upgrades, 0);
      expect(state.isLocked, isFalse);
      expect(state.isDirty, isTrue);
    });

    testWidgets('a copy shows the notice before choosing where', (
      tester,
    ) async {
      FilePicker.platform = _FakeFilePicker(savePath: '/tmp/old-copy');
      addTearDown(() => FilePicker.platform = _FakeFilePicker());
      final state = FakeVaultState(
        initialFilePath: '/tmp/old.kdbx',
        kdbx3: true,
      );
      await _unlockVault(tester, state);

      await _openVaultActions(tester);
      await tester.tap(find.widgetWithText(MButton, 'Save a copy…'));
      await tester.pump();
      await tester.pump();
      expect(find.text(notice), findsOneWidget);
      await tester.tap(dialogButton('Save'));
      await tester.pump();
      await tester.pump();
      await enterPasswordAndSave(tester, 'copy-pass');

      expect(state.kdbx4Upgrades, 1);
      expect(state.copiedDatabasePaths, <String>['/tmp/old-copy.kdbx']);
    });
  });

  testWidgets(
    'save a copy writes alternate path without clearing dirty state',
    (tester) async {
      FilePicker.platform = _FakeFilePicker(savePath: '/tmp/vault-copy');
      addTearDown(() => FilePicker.platform = _FakeFilePicker());

      final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
      await _unlockVault(tester, state);
      state.makeDirty();
      await tester.pump();

      await _openVaultActions(tester);
      await tester.tap(find.widgetWithText(MButton, 'Save a copy…'));
      await tester.pump();

      final passwordField = find.descendant(
        of: find.byType(MDialog),
        matching: find.byType(EditableText),
      );
      expect(passwordField, findsOneWidget);

      await tester.enterText(passwordField, 'copy-pass');
      await tester.pump();
      await tester.tap(
        find.descendant(of: find.byType(MDialog), matching: find.text('Save')),
      );
      await tester.pump();
      await tester.pump();

      expect(state.copiedDatabasePaths, <String>['/tmp/vault-copy.kdbx']);
      expect(state.copiedDatabasePasswords, <String>['copy-pass']);
      expect(state.lastFilePath, '/tmp/vault.kdbx');
      expect(state.isDirty, isTrue);
      expect(state.isLocked, isFalse);
    },
  );

  testWidgets('save a copy will not replace the open vault', (tester) async {
    FilePicker.platform = _FakeFilePicker(savePath: '/tmp/vault.kdbx');
    addTearDown(() => FilePicker.platform = _FakeFilePicker());
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);

    await _openVaultActions(tester);
    await tester.tap(find.widgetWithText(MButton, 'Save a copy…'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(MDialog), findsNothing);
    expect(
      find.text(
        'Could not save a copy. vault.kdbx is a vault you have open. '
        'Choose a new file.',
      ),
      findsOneWidget,
    );
    expect(state.copiedDatabasePaths, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('save a copy will not replace a file the dialog did not name', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('manykee-copy-');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/backup.kdbx').writeAsStringSync('older backup');
    FilePicker.platform = _FakeFilePicker(savePath: '${dir.path}/backup');
    addTearDown(() => FilePicker.platform = _FakeFilePicker());
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);

    await _openVaultActions(tester);
    await tester.tap(find.widgetWithText(MButton, 'Save a copy…'));
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'Could not save a copy. backup.kdbx already exists. '
        'Choose another name.',
      ),
      findsOneWidget,
    );
    expect(state.copiedDatabasePaths, isEmpty);
    expect(File('${dir.path}/backup.kdbx').readAsStringSync(), 'older backup');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('dirty lock can be cancelled without losing changes', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    state.makeDirty();
    await tester.pump();

    await tester.tap(find.widgetWithText(MButton, 'Lock'));
    await tester.pump();

    expect(find.text("Save changes to '/tmp/vault.kdbx'?"), findsWidgets);
    expect(
      find.text(
        "Save them before locking, or discard them. Discarded changes "
        "can't be brought back.",
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: find.byType(MDialog), matching: find.text('Cancel')),
    );
    await tester.pump();

    expect(state.isLocked, isFalse);
    expect(state.isDirty, isTrue);
    expect(find.widgetWithText(MButton, 'Lock'), findsOneWidget);
  });

  testWidgets('dirty lock can save first and then lock', (tester) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    state.makeDirty();
    await tester.pump();

    await tester.tap(find.widgetWithText(MButton, 'Lock'));
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byType(MDialog), matching: find.text('Save')),
    );
    await tester.pump();

    final passwordField = find.descendant(
      of: find.byType(MDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(passwordField, 'save-before-lock');
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byType(MDialog), matching: find.text('Save')),
    );
    await tester.pump();
    await tester.pump();

    expect(state.savedPasswords, <String>['save-before-lock']);
    expect(state.isLocked, isTrue);
    expect(state.isDirty, isFalse);
    expect(find.text('Vault locked'), findsOneWidget);
  });

  testWidgets('dirty discard confirms and locks without saving', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    state.makeDirty();
    await tester.pump();

    await _openVaultActions(tester);
    // A menu row is quiet; only the dialog's confirm button is solid red.
    expect(
      tester.widget<MButton>(find.widgetWithText(MButton, 'Discard changes')),
      isA<MButton>().having(
        (button) => button.variant,
        'variant',
        MButtonVariant.destructiveGhost,
      ),
    );
    await tester.tap(find.widgetWithText(MButton, 'Discard changes'));
    await tester.pump();

    expect(find.text("Discard changes to '/tmp/vault.kdbx'?"), findsOneWidget);
    final confirm = find.descendant(
      of: find.byType(MDialog),
      matching: find.widgetWithText(MButton, 'Discard'),
    );
    expect(tester.widget<MButton>(confirm).variant, MButtonVariant.destructive);
    await tester.tap(
      find.descendant(of: find.byType(MDialog), matching: find.text('Discard')),
    );
    await tester.pump();
    await tester.pump();

    expect(state.savedPasswords, isEmpty);
    expect(state.isLocked, isTrue);
    expect(state.isDirty, isFalse);
    expect(find.text('Vault locked'), findsOneWidget);
  });

  testWidgets('editing a scrubbed entry preserves its protected password', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': 'alice',
        'URL': 'https://example.test',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{'Password': true},
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').first);
    await tester.pump();

    final formFields = find.descendant(
      of: find.byType(MDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(formFields.first, 'Renamed example');
    await tester.pump();
    final saveEntry = find.descendant(
      of: find.byType(MDialog),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(saveEntry);
    await tester.tap(saveEntry);
    await tester.pump();

    expect(state.updatedEntryFields, hasLength(1));
    expect(state.updatedEntryFields.single['Title'], 'Renamed example');
    expect(
      state.updatedEntryFields.single,
      isNot(contains('Password')),
      reason: 'a scrubbed protected value must not be overwritten with empty',
    );
    expect(state.updatedProtectedFields.single, isEmpty);
  });

  testWidgets('the detail shows the saved values after an edit', (
    tester,
  ) async {
    final state = _ReselectingVaultState();
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    expect(find.text('alice'), findsWidgets);

    await state.changeEntry('e1', <EntryChange>[
      EntryChange.setField('UserName', 'bob'),
    ]);
    await tester.pump();
    await tester.pump();

    expect(find.text('bob'), findsWidgets);
    expect(find.text('alice'), findsNothing);
  });

  testWidgets('editing omits every untouched scrubbed protected field', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': '',
        'URL': 'https://example.test',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{
          'UserName': true,
          'Password': true,
          'Notes': true,
        },
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').first);
    await tester.pump();
    final saveEntry = find.descendant(
      of: find.byType(MDialog),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(saveEntry);
    await tester.tap(saveEntry);
    await tester.pump();

    expect(
      state.updatedEntryFields.single,
      isNot(
        anyOf(contains('UserName'), contains('Password'), contains('Notes')),
      ),
    );
    expect(state.updatedProtectedFields.single, isEmpty);
  });

  testWidgets('replacing a scrubbed standard field keeps it protected', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': '',
        'URL': '',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{
          'UserName': true,
          'Password': true,
          'Notes': true,
        },
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').first);
    await tester.pump();
    final formFields = find.descendant(
      of: find.byType(MDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(formFields.at(1), 'replacement-user');
    await tester.pump();
    final saveEntry = find.descendant(
      of: find.byType(MDialog),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(saveEntry);
    await tester.tap(saveEntry);
    await tester.pump();

    expect(state.updatedEntryFields.single['UserName'], 'replacement-user');
    expect(state.updatedEntryFields.single, isNot(contains('Password')));
    expect(state.updatedEntryFields.single, isNot(contains('Notes')));
    expect(state.updatedProtectedFields.single, const <String>{'UserName'});
  });

  testWidgets('editing does not preload native protected field values', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': 'native-protected-user',
        'Password': 'native-protected-password',
        'URL': 'https://native-protected.example',
        'Notes': 'native protected notes',
        EntryPayloadKeys.protected: <String, bool>{
          'UserName': true,
          'Password': true,
          'URL': true,
          'Notes': true,
        },
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').first);
    await tester.pump();

    final formFields = find.descendant(
      of: find.byType(MDialog),
      matching: find.byType(EditableText),
    );
    expect(
      tester
          .widgetList<EditableText>(formFields)
          .map((field) => field.controller.text),
      <String>['Example', '', '', '', ''],
    );
    expect(find.text('native-protected-user'), findsNothing);
    expect(find.text('native-protected-password'), findsNothing);
    expect(find.text('https://native-protected.example'), findsNothing);
    expect(find.text('native protected notes'), findsNothing);

    final saveEntry = find.descendant(
      of: find.byType(MDialog),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(saveEntry);
    await tester.tap(saveEntry);
    await tester.pump();

    expect(
      state.updatedEntryFields.single,
      isNot(
        anyOf(
          contains('UserName'),
          contains('Password'),
          contains('URL'),
          contains('Notes'),
        ),
      ),
    );
    expect(state.updatedProtectedFields.single, isEmpty);
  });

  testWidgets('secret read failures show feedback without leaking errors', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': 'alice',
        'URL': '',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{'Password': true},
      },
      entryFieldReadError: StateError('backend unavailable'),
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Reveal password').first);
    await tester.pump();
    await tester.pump();

    expect(find.text('Could not read the password.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('entry detail shows TOTP, tags, and custom protected fields', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': 'alice',
        'URL': 'https://example.test',
        'Notes': 'Recovery account',
        EntryPayloadKeys.tags: 'work, admin',
        'Environment': 'Production',
        'API token': '',
        EntryPayloadKeys.protected: <String, bool>{
          'Password': true,
          'API token': true,
        },
      },
      entryFieldValues: const <String, String>{
        'Password': 'hunter2',
        'API token': 'secret-token',
      },
      totp: const <String, dynamic>{
        'code': '123456',
        'valid_for': 30,
        'period': 30,
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    expect(find.text('123 456'), findsOneWidget);
    expect(find.text('Refreshes in 30s'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Production'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('secret-token'), findsNothing);

    await tester.scrollUntilVisible(
      find.bySemanticsLabel('Reveal API token'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.bySemanticsLabel('Reveal API token').first);
    await tester.pump();
    expect(find.text('secret-token'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('admin'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('work'), findsOneWidget);
    expect(find.text('admin'), findsOneWidget);
  });

  testWidgets('entry detail reveals protected standard fields on demand', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': '',
        'URL': '',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{
          'UserName': true,
          'URL': true,
          'Notes': true,
        },
      },
      entryFieldValues: const <String, String>{
        'UserName': 'protected-user',
        'URL': 'https://protected.example',
        'Notes': 'protected notes',
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    expect(find.text('protected-user'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Reveal username').first);
    await tester.pump();
    expect(find.text('protected-user'), findsOneWidget);
  });

  testWidgets('a delayed secret reveal cannot cross into another entry', (
    tester,
  ) async {
    final delayedSecret = Completer<String?>();
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialEntries: <VaultEntry>[
        VaultEntry(
          uuid: 'e1',
          title: 'First entry',
          username: '',
          url: '',
          groupUuid: 'g1',
        ),
        VaultEntry(
          uuid: 'e2',
          title: 'Second entry',
          username: '',
          url: '',
          groupUuid: 'g1',
        ),
      ],
      entryFields: const <String, dynamic>{
        'Title': 'Entry detail',
        'UserName': '',
        'URL': '',
        'Notes': '',
        EntryPayloadKeys.protected: <String, bool>{'Password': true},
      },
      entryFieldLoader: (entryUuid, fieldName) {
        if (entryUuid == 'e1' && fieldName == 'Password') {
          return delayedSecret.future;
        }
        return Future<String?>.value('second-secret');
      },
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('First entry'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Reveal password').first);
    await tester.pump();

    await tester.tap(find.text('Second entry'));
    await tester.pump();
    await tester.pump();
    delayedSecret.complete('first-entry-secret');
    await tester.pump();

    expect(state.selectedEntry?.uuid, 'e2');
    expect(find.text('first-entry-secret'), findsNothing);
  });

  testWidgets('vault-wide search shows matches with their group breadcrumb', (
    tester,
  ) async {
    final general = VaultGroup(uuid: 'g1', name: 'General');
    final infrastructure = VaultGroup(uuid: 'g2', name: 'Infrastructure');
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialGroups: <VaultGroup>[general, infrastructure],
      searchableEntries: <VaultEntry>[
        VaultEntry(
          uuid: 'e1',
          title: 'Example',
          username: 'alice',
          url: '',
          groupUuid: 'g1',
          breadcrumb: 'General',
        ),
        VaultEntry(
          uuid: 'e2',
          title: 'Company VPN',
          username: 'alex',
          url: 'https://vpn.example.test',
          groupUuid: 'g2',
          breadcrumb: 'Root > Work > Infrastructure',
        ),
        VaultEntry(
          uuid: 'e3',
          title: 'Protected VPN title',
          username: '',
          url: '',
          groupUuid: 'g2',
          breadcrumb: 'Protected',
          protectedFields: const <String>{'Title'},
        ),
        VaultEntry(
          uuid: 'e4',
          title: 'Spare VPN key',
          username: '',
          url: '',
          groupUuid: '',
          breadcrumb: 'Root',
        ),
      ],
    );
    await _unlockVault(tester, state);

    await tester.enterText(find.byType(EditableText).first, 'vpn');
    await tester.pump();

    expect(find.text('Search results'), findsOneWidget);
    expect(find.text('Company VPN'), findsOneWidget);
    expect(find.text('Protected entry'), findsNothing);
    // The path starts below the vault root; only an entry that sits in the
    // root itself names it.
    expect(find.text('alex · Work > Infrastructure'), findsOneWidget);
    expect(find.text('Vault root'), findsNWidgets(2));
    expect(find.textContaining('Root >'), findsNothing);
    expect(find.text('Example'), findsNothing);

    await tester.tap(find.text('Company VPN'));
    await tester.pump();
    await tester.pump();

    expect(state.selectedGroup?.uuid, 'g2');
    expect(state.selectedEntry?.uuid, 'e2');
  });

  testWidgets('newer search navigation cancels a slower group selection', (
    tester,
  ) async {
    final delayedGroup = Completer<void>();
    final general = VaultGroup(uuid: 'g1', name: 'General');
    final infrastructure = VaultGroup(uuid: 'g2', name: 'Infrastructure');
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialGroups: <VaultGroup>[general, infrastructure],
      searchableEntries: <VaultEntry>[
        VaultEntry(
          uuid: 'e1',
          title: 'First result',
          username: '',
          url: '',
          groupUuid: 'g1',
        ),
        VaultEntry(
          uuid: 'e2',
          title: 'Second result',
          username: '',
          url: '',
          groupUuid: 'g2',
        ),
      ],
      selectGroupLoader: (group) =>
          group.uuid == 'g2' ? delayedGroup.future : Future<void>.value(),
    );
    await _unlockVault(tester, state);
    await tester.enterText(find.byType(EditableText).first, 'result');
    await tester.pump();

    await tester.tap(find.text('Second result'));
    await tester.pump();
    await tester.tap(find.text('First result'));
    await tester.pump();
    delayedGroup.complete();
    await tester.pump();

    expect(state.selectedGroup?.uuid, 'g1');
    expect(state.selectedEntry?.uuid, 'e1');
  });

  testWidgets('the entry form generates a password and shows it', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Generate password').last);
    await tester.pump();
    expect(find.bySemanticsLabel('Hide password'), findsWidgets);
    final save = find.descendant(
      of: find.byType(MDialog),
      matching: find.text('Save'),
    );
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = state.updatedEntryFields.single['Password']!;
    expect(saved.length, 20);
    expect(find.text(saved), findsNothing);
  });

  testWidgets('history lists versions and restores one after asking', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx')
      ..history = <EntryVersion>[
        EntryVersion(
          index: 0,
          modified: DateTime(2026, 12, 8, 10, 21),
          title: 'Example',
          username: 'alice',
          changed: const <String>['UserName', 'PIN'],
        ),
        EntryVersion(
          index: 1,
          modified: DateTime(2026, 11, 2, 9, 5),
          title: 'Old example',
          username: '',
          changed: const <String>['Title'],
        ),
      ];
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Entry history').last);
    await tester.pumpAndSettle();

    expect(find.text('8 Dec 2026, 10:21'), findsOneWidget);
    expect(find.text('Changed after this: Username, PIN'), findsOneWidget);
    expect(find.text('Old example'), findsOneWidget);
    await tester.tap(
      find.bySemanticsLabel('Restore the version from 2 Nov 2026, 09:05'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Restore the version from 2 Nov 2026, 09:05?'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Example will go back to how it was on 2 Nov 2026, 09:05. '
        'The current values stay in its history.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Restore'));
    await tester.pumpAndSettle();

    expect(state.calls, <String>['restore version 1 of e1']);
    expect(
      find.text('Restored the version from 2 Nov 2026, 09:05.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('history says when there is nothing yet', (tester) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Entry history').last);
    await tester.pumpAndSettle();

    expect(
      find.text(
        'No earlier versions yet. Each change keeps the version before it.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(state.calls, isEmpty);
  });

  testWidgets('attachments are listed, saved, added and removed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final picker = _FakeFilePicker(
      savePath: '/tmp/scan.pdf',
      picked: PlatformFile(
        name: 'scan.pdf',
        size: 3,
        bytes: Uint8List.fromList(<int>[7, 8, 9]),
      ),
    );
    FilePicker.platform = picker;
    addTearDown(() => FilePicker.platform = _FakeFilePicker());
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        EntryPayloadKeys.attachments: <Map<String, Object>>[
          <String, Object>{'name': 'scan.pdf', 'size': 2048},
          <String, Object>{'name': 'notes.txt', 'size': 12},
        ],
      },
    );
    state.attachments['scan.pdf'] = Uint8List.fromList(<int>[1, 2, 3]);
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    expect(find.text('scan.pdf'), findsOneWidget);
    // The Attachments heading says what the rows are; no paperclip per row.
    expect(
      find.byWidgetPredicate(
        (widget) => widget is MIcon && widget.icon == MIconData.attachment,
      ),
      findsNothing,
    );
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('12 bytes'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Save scan.pdf').last);
    await tester.pumpAndSettle();
    expect(picker.saved.single.$1, 'scan.pdf');
    expect(picker.saved.single.$2, <int>[1, 2, 3]);
    expect(find.text('Saved scan.pdf.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    // Adding a file with a name the entry has asks before replacing.
    await tester.tap(find.text('Add attachment'));
    await tester.pumpAndSettle();
    expect(find.text("Replace 'scan.pdf'?"), findsOneWidget);
    expect(
      find.text(
        'Example already has scan.pdf. The new file will replace it, '
        "and the entry's history keeps the old one.",
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Replace'));
    await tester.pumpAndSettle();
    expect(state.attachments['scan.pdf'], <int>[7, 8, 9]);

    await tester.tap(find.bySemanticsLabel('Remove notes.txt').last);
    await tester.pumpAndSettle();
    expect(
      find.text(
        "notes.txt will be removed from Example. The entry's history keeps "
        'a copy.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(state.calls, <String>['attach scan.pdf', 'detach notes.txt']);
  });

  testWidgets('expired entries are marked in the list and the detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialEntries: <VaultEntry>[
        VaultEntry(
          uuid: 'e1',
          title: 'Example',
          username: 'alice',
          url: '',
          groupUuid: 'g1',
          expires: DateTime.utc(2020, 3, 1),
        ),
        VaultEntry(
          uuid: 'e2',
          title: 'Fresh',
          username: '',
          url: '',
          groupUuid: 'g1',
          expires: DateTime.utc(2999),
        ),
      ],
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        EntryPayloadKeys.expires: '2020-03-01T12:00:00Z',
      },
    );
    await _unlockVault(tester, state);

    expect(find.text('Expired'), findsOneWidget);
    expect(find.bySemanticsLabel('Example, expired'), findsWidgets);
    expect(find.bySemanticsLabel('Fresh, expired'), findsNothing);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Expired'), findsNWidgets(2));
    expect(
      find.text(formatLocalTime(DateTime.utc(2020, 3, 1, 12))),
      findsOneWidget,
    );
  });

  testWidgets('the entry form sets and clears the expiry', (tester) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        EntryPayloadKeys.expires: '2027-01-31T12:00:00Z',
      },
    );
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    // Saving without touching the expiry leaves it alone.
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Expiry date'), findsWidgets);
    await tester.tap(find.widgetWithText(MButton, 'Save'));
    await tester.pumpAndSettle();
    expect(
      state.changedEntries.last.where(
        (change) => change.toJson()['op'] == 'set_expiry',
      ),
      isEmpty,
    );

    // Unticking Expires clears it.
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Expires').last);
    await tester.pump();
    expect(find.bySemanticsLabel('Expiry date'), findsNothing);
    await tester.tap(find.widgetWithText(MButton, 'Save'));
    await tester.pumpAndSettle();
    expect(state.changedEntries.last.last, EntryChange.setExpiry(null));
  });

  testWidgets('a typed expiry date keeps the saved time of day', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        EntryPayloadKeys.expires: '2027-01-31T12:30:00Z',
      },
    );
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();

    // Typing clears the field on the way, as selecting it and typing over
    // it does.
    final input = find.descendant(
      of: find.byType(MDateField),
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, '');
    await tester.pump();
    await tester.enterText(input, '2027-02-15');
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Save'));
    await tester.pumpAndSettle();

    final saved = DateTime.utc(2027, 1, 31, 12, 30).toLocal();
    expect(
      state.changedEntries.last.last,
      EntryChange.setExpiry(DateTime(2027, 2, 15, saved.hour, saved.minute)),
    );
  });

  testWidgets('a new expiry needs a date before saving', (tester) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Expires').last);
    await tester.pump();
    expect(find.text('Choose a date.'), findsOneWidget);
    expect(
      tester.widget<MButton>(find.widgetWithText(MButton, 'Save')).onPressed,
      isNull,
    );
  });

  testWidgets('custom fields can share a name with the metadata', (
    tester,
  ) async {
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'Account': '42',
        'expires': 'next spring',
        'protected': 'yes',
        EntryPayloadKeys.expires: null,
        EntryPayloadKeys.attachments: <Object>[],
        EntryPayloadKeys.protected: <String, bool>{},
      },
    );
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Account'), findsOneWidget);
    expect(find.text('expires'), findsOneWidget);
    expect(find.text('next spring'), findsOneWidget);
    expect(find.text('protected'), findsOneWidget);
    expect(find.text('Expires'), findsNothing);
  });

  testWidgets('text buttons in the detail and the form carry no icon', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{'Title': 'Example', 'Account': '42'},
    );
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();

    void expectNoIconInTextButtons() {
      for (final button in find.byType(MButton).evaluate()) {
        final inside = find.descendant(
          of: find.byWidget(button.widget),
          matching: find.byType(Text),
        );
        if (inside.evaluate().isEmpty) continue;
        expect(
          find.descendant(
            of: find.byWidget(button.widget),
            matching: find.byType(MIcon),
          ),
          findsNothing,
          reason: tester.widget<Text>(inside.first).data,
        );
      }
    }

    expect(find.text('Add attachment'), findsOneWidget);
    expectNoIconInTextButtons();
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();
    expect(find.text('Add field'), findsOneWidget);
    expectNoIconInTextButtons();
  });

  testWidgets('the entry form edits custom fields as one change', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      entryFields: const <String, dynamic>{
        'Title': 'Example',
        'UserName': 'alice',
        'Account': '42',
        'PIN': '',
        EntryPayloadKeys.protected: <String, bool>{'PIN': true},
      },
      entryFieldValues: const <String, String>{'PIN': '1234'},
    );
    await _unlockVault(tester, state);
    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Edit entry').last);
    await tester.pumpAndSettle();

    // A protected value starts hidden and blank, and reveals on request.
    expect(
      find.text('Leave this field unchanged to keep the saved value.'),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Reveal PIN').last);
    await tester.pumpAndSettle();
    expect(find.text('1234'), findsOneWidget);

    // Rename Account, remove PIN, add a protected field.
    final names = find.bySemanticsLabel('Field name');
    await tester.enterText(
      find.descendant(of: names.first, matching: find.byType(EditableText)),
      'Account number',
    );
    await tester.tap(find.bySemanticsLabel('Remove PIN').last);
    await tester.pump();
    await tester.tap(find.text('Add field'));
    await tester.pump();
    await tester.pump();

    // The new row's name takes the focus.
    final newName = tester.widget<EditableText>(
      find.descendant(
        of: find.bySemanticsLabel('Field name').last,
        matching: find.byType(EditableText),
      ),
    );
    expect(newName.focusNode.hasFocus, isTrue);

    // A blank or taken name blocks saving.
    final save = find.widgetWithText(MButton, 'Save');
    expect(tester.widget<MButton>(save).onPressed, isNull);
    await tester.enterText(
      find.descendant(
        of: find.bySemanticsLabel('Field name').last,
        matching: find.byType(EditableText),
      ),
      'Password',
    );
    await tester.pump();
    expect(find.text('Password is a standard field.'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.bySemanticsLabel('Field name').last,
        matching: find.byType(EditableText),
      ),
      'Recovery',
    );
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.bySemanticsLabel('Recovery value').last,
        matching: find.byType(EditableText),
      ),
      'word list',
    );
    await tester.tap(find.bySemanticsLabel('Protect Recovery').last);
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(state.changedEntries, hasLength(1));
    final custom = state.changedEntries.single
        .where(
          (change) =>
              change.toJson()['op'] != 'set_field' ||
              change.toJson()['name'] == 'Recovery',
        )
        .toList();
    expect(custom, <EntryChange>[
      EntryChange.removeField('PIN'),
      EntryChange.renameField('Account', 'Account number'),
      EntryChange.setField('Recovery', 'word list', protected: true),
    ]);
  });

  testWidgets('a failed save names what failed without the raw error', (
    tester,
  ) async {
    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx')
      ..saveError = Exception('KeePassError(-4): Failed to save database: io');
    await _unlockVault(tester, state);
    state.makeDirty();
    await tester.pump();

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'correct');
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Save').last);
    await tester.pump();
    await tester.pump();

    expect(find.text('Could not save the changes.'), findsOneWidget);
    expect(find.textContaining('KeePassError'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('delete says where things go, and the bin deletes for good', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialGroups: <VaultGroup>[
        VaultGroup(uuid: 'g1', name: 'General'),
        VaultGroup(
          uuid: 'bin',
          name: 'Recycle Bin',
          children: <VaultGroup>[VaultGroup(uuid: 'old', name: 'Old')],
        ),
      ],
    );
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('Restore entry'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Delete entry').last);
    await tester.pumpAndSettle();
    expect(find.text("Delete 'Example'?"), findsOneWidget);
    expect(
      find.text(
        'Example will move to the Recycle Bin, where you can restore it.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Actions for General').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete group'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'General and everything in it will move to the Recycle Bin, '
        'where you can restore them.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // A group in the bin is deleted for good, after saying so.
    await tester.tap(find.bySemanticsLabel('Actions for Old').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete group'), findsNothing);
    await tester.tap(find.text('Delete for good'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Old and everything in it will be deleted for good. '
        "This can't be undone.",
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Delete'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Actions for Old').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore group'));
    await tester.pumpAndSettle();
    expect(find.text('Restored Old.'), findsOneWidget);

    // Nothing new is created in the bin.
    await tester.tap(find.text('Recycle Bin'));
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('New entry'), findsNothing);

    // An entry in the bin is restored, or deleted for good.
    state.selectEntry(
      VaultEntry(
        uuid: 'e2',
        title: 'Deleted',
        username: '',
        url: '',
        groupUuid: 'old',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('Edit entry'), findsWidgets);
    expect(find.bySemanticsLabel('Delete entry'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Delete entry for good').last);
    await tester.pumpAndSettle();
    expect(find.text("Delete 'Deleted' for good?"), findsOneWidget);
    expect(
      find.text("Deleted will be deleted for good. This can't be undone."),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Restore entry').last);
    await tester.pumpAndSettle();
    expect(find.text('Restored Deleted.'), findsOneWidget);

    expect(state.calls, <String>[
      'purge old',
      'restore old',
      'purge e2',
      'restore e2',
    ]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('emptying the Recycle Bin names what goes', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialGroups: <VaultGroup>[
        VaultGroup(uuid: 'g1', name: 'General'),
        VaultGroup(uuid: 'bin', name: 'Recycle Bin'),
      ],
    );
    await _unlockVault(tester, state);

    await tester.tap(find.bySemanticsLabel('Actions for Recycle Bin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty Recycle Bin'));
    await tester.pumpAndSettle();
    expect(find.text('The Recycle Bin is already empty.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    state.entryCounts = <String, int>{'bin': 2};
    await tester.tap(find.bySemanticsLabel('Actions for Recycle Bin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty Recycle Bin'));
    await tester.pumpAndSettle();
    expect(find.text('Empty the Recycle Bin?'), findsOneWidget);
    expect(
      find.text("2 entries will be deleted for good. This can't be undone."),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Empty'));
    await tester.pumpAndSettle();
    expect(state.calls, <String>['empty']);

    // One group reads as "it", more as "them".
    state.entryCounts = <String, int>{};
    state.replaceGroups(<VaultGroup>[
      VaultGroup(uuid: 'g1', name: 'General'),
      VaultGroup(
        uuid: 'bin',
        name: 'Recycle Bin',
        children: <VaultGroup>[VaultGroup(uuid: 'old', name: 'Old')],
      ),
    ]);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Actions for Recycle Bin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty Recycle Bin'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'the group Old, with everything in it, will be deleted for good. '
        "This can't be undone.",
      ),
      findsNothing,
    );
    expect(
      find.text(
        'The group Old, with everything in it, will be deleted for good. '
        "This can't be undone.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('with the Recycle Bin off, delete says it is for good', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final state = FakeVaultState(
      initialFilePath: '/tmp/vault.kdbx',
      initialGroups: <VaultGroup>[VaultGroup(uuid: 'g1', name: 'General')],
    )..binEnabled = false;
    await _unlockVault(tester, state);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Delete entry for good').last);
    await tester.pumpAndSettle();
    expect(
      find.text("Example will be deleted for good. This can't be undone."),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(state.calls, <String>['purge e1']);
  });

  testWidgets('compact vault navigation fits without layout overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = FakeVaultState(initialFilePath: '/tmp/vault.kdbx');
    await _unlockVault(tester, state);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('General'));
    await tester.pump();
    expect(find.text('Example'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Example'));
    await tester.pump();
    await tester.pump();
    // The back bar names the group to return to; the entry title appears
    // once, as the detail heading.
    expect(find.text('General'), findsOneWidget);
    expect(find.text('Example'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Each value keeps its copy button on its own row.
    final value = tester.getRect(find.text('alice'));
    final copy = tester.getRect(find.bySemanticsLabel('Copy username').last);
    expect(copy.left, greaterThan(value.left));
    expect(copy.top, lessThan(value.bottom));
    expect(copy.bottom, greaterThan(value.top));
  });
}

Future<void> _openVaultActions(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Vault actions').first);
  await tester.pump();
}

Future<void> _unlockVault(WidgetTester tester, FakeVaultState state) async {
  await tester.pumpWidget(appWith(state));

  await tester.tap(find.byType(MTextField));
  await tester.pump();
  await tester.enterText(find.byType(EditableText), 'correct');
  await tester.pump();
  await tester.tap(find.text('Unlock'));
  await tester.pump();
  await tester.pump();

  expect(state.isLocked, isFalse);
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker({this.savePath, this.picked});

  final String? savePath;
  final PlatformFile? picked;
  final List<(String?, Uint8List?)> saved = <(String?, Uint8List?)>[];

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool readSequential = false,
    bool lockParentWindow = false,
  }) async => picked == null ? null : FilePickerResult(<PlatformFile>[picked!]);

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saved.add((fileName, bytes));
    return savePath;
  }
}

/// Like the real states, saves the edit and points the selection at the
/// reloaded entry, a new object with the same uuid.
class _ReselectingVaultState extends FakeVaultState {
  _ReselectingVaultState() : super(initialFilePath: '/tmp/vault.kdbx');

  final Map<String, dynamic> _saved = <String, dynamic>{
    'Title': 'Example',
    'UserName': 'alice',
  };

  @override
  Future<Map<String, dynamic>> readEntryFields(String entryUuid) async =>
      Map<String, dynamic>.of(_saved);

  @override
  Future<void> changeEntry(String entryUuid, List<EntryChange> changes) async {
    for (final change in changes) {
      final json = change.toJson();
      _saved[json['name']! as String] = json['value'];
    }
    final reloaded = VaultEntry(
      uuid: entryUuid,
      title: _saved['Title'] as String,
      username: _saved['UserName'] as String,
      url: '',
    );
    entriesValue = <VaultEntry>[reloaded];
    selectedEntryValue = reloaded;
    markDirty();
  }
}
