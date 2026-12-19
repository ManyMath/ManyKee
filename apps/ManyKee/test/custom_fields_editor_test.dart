import 'package:flutter_test/flutter_test.dart';
import 'package:manykee/src/state/entry_change.dart';
import 'package:manykee/src/vault/custom_fields_editor.dart';

void main() {
  final saved = customFieldDrafts(<String, dynamic>{
    'Title': 'Bank',
    'UserName': 'alice',
    'Account': '42',
    'PIN': '',
    'expires': 'next spring',
    EntryPayloadKeys.tags: <String>['money'],
    EntryPayloadKeys.expires: null,
    EntryPayloadKeys.attachments: <Object>[],
    EntryPayloadKeys.protected: <String, bool>{'PIN': true, 'Account': false},
  });

  test('only custom fields become drafts, protected values blank', () {
    expect(saved.map((draft) => draft.name), <String>[
      'Account',
      'PIN',
      'expires',
    ]);
    expect(saved[0].value, '42');
    expect(saved[1].protected, isTrue);
    expect(saved[1].value, '');
  });

  test('untouched fields change nothing', () {
    expect(customFieldChanges(saved, const <String>{}), isEmpty);
  });

  test('add, edit, rename, protect and remove become changes', () {
    final edited = <CustomFieldDraft>[
      saved[0].copyWith(
        name: 'Account number',
        value: '43',
        valueTouched: true,
      ),
      saved[1].copyWith(protected: false),
      const CustomFieldDraft(
        id: 9,
        name: 'Recovery',
        value: 'x',
        protected: true,
      ),
    ];

    expect(customFieldChanges(edited, const <String>{'Old'}), <EntryChange>[
      EntryChange.removeField('Old'),
      EntryChange.renameField('Account', 'Account number'),
      EntryChange.setField('Account number', '43'),
      EntryChange.setProtected('PIN', false),
      EntryChange.setField('Recovery', 'x', protected: true),
    ]);
  });

  test('names must be filled in, storable, free and not standard', () {
    String? error(String name) {
      final draft = saved[0].copyWith(name: name);
      return customFieldNameError(draft, <CustomFieldDraft>[draft, saved[1]]);
    }

    expect(error('Account'), isNull);
    expect(error('  '), 'Enter a name.');
    expect(error('Password'), 'Password is a standard field.');
    expect(error('expires'), isNull);
    expect(error('protected'), isNull);
    expect(error('Card\tPIN'), 'Remove the tab or line break from the name.');
    expect(error('PIN'), 'Another field has this name.');
  });
}
