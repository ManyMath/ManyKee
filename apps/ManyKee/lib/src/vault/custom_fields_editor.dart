import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:manyui/manyui.dart';

import '../state/entry_change.dart';

/// Field names the entry form edits on its own, or that would clash with
/// what the vault reports beside the fields.
const Set<String> _standardNames = <String>{
  'Title',
  'UserName',
  'Password',
  'URL',
  'Notes',
};
const Set<String> _reservedNames = <String>{
  'Tags',
  'protected',
  'custom_data',
  'expires',
  'attachments',
};

/// One custom field as the form edits it.
@immutable
class CustomFieldDraft {
  const CustomFieldDraft({
    required this.id,
    required this.name,
    required this.value,
    required this.protected,
    this.originalName,
    this.originallyProtected = false,
    this.valueTouched = false,
  });

  /// Stable across edits, so each row keeps its text fields.
  final int id;

  /// The saved name, or null for a field added in this form.
  final String? originalName;
  final bool originallyProtected;
  final String name;
  final String value;
  final bool protected;

  /// Whether the value was typed in. A protected saved value starts blank
  /// and is kept unless it is.
  final bool valueTouched;

  bool get isNew => originalName == null;

  CustomFieldDraft copyWith({
    String? name,
    String? value,
    bool? protected,
    bool? valueTouched,
  }) => CustomFieldDraft(
    id: id,
    originalName: originalName,
    originallyProtected: originallyProtected,
    name: name ?? this.name,
    value: value ?? this.value,
    protected: protected ?? this.protected,
    valueTouched: valueTouched ?? this.valueTouched,
  );
}

/// The custom fields in a `readEntryFields` payload, as drafts. Protected
/// values are left blank: they are kept unless typed over.
List<CustomFieldDraft> customFieldDrafts(Map<String, dynamic> fields) {
  final rawProtected = fields['protected'];
  final protectedNames = rawProtected is Map
      ? <String>{
          for (final entry in rawProtected.entries)
            if (entry.value == true) entry.key.toString(),
        }
      : const <String>{};
  final drafts = <CustomFieldDraft>[];
  for (final entry in fields.entries) {
    if (_standardNames.contains(entry.key) ||
        _reservedNames.contains(entry.key)) {
      continue;
    }
    final isProtected = protectedNames.contains(entry.key);
    drafts.add(
      CustomFieldDraft(
        id: drafts.length,
        originalName: entry.key,
        originallyProtected: isProtected,
        name: entry.key,
        value: isProtected ? '' : entry.value?.toString() ?? '',
        protected: isProtected,
      ),
    );
  }
  return drafts;
}

/// What is wrong with [draft]'s name among [drafts], or null.
String? customFieldNameError(
  CustomFieldDraft draft,
  List<CustomFieldDraft> drafts,
) {
  final name = draft.name.trim();
  if (name.isEmpty) return 'Enter a name.';
  if (_standardNames.contains(name)) return '$name is a standard field.';
  if (_reservedNames.contains(name)) return 'Choose a different name.';
  final clash = drafts.any(
    (other) => other.id != draft.id && other.name.trim() == name,
  );
  return clash ? 'Another field has this name.' : null;
}

/// The changes that turn the saved custom fields into [drafts], given the
/// saved fields the form [removed].
List<EntryChange> customFieldChanges(
  List<CustomFieldDraft> drafts,
  Set<String> removed,
) {
  final changes = <EntryChange>[
    // Removals first, so a new field can take a removed field's name.
    for (final name in removed) EntryChange.removeField(name),
  ];
  for (final draft in drafts) {
    final name = draft.name.trim();
    final original = draft.originalName;
    if (original == null) {
      changes.add(
        EntryChange.setField(name, draft.value, protected: draft.protected),
      );
      continue;
    }
    if (name != original) changes.add(EntryChange.renameField(original, name));
    if (draft.valueTouched) {
      changes.add(
        EntryChange.setField(name, draft.value, protected: draft.protected),
      );
    } else if (draft.protected != draft.originallyProtected) {
      changes.add(EntryChange.setProtected(name, draft.protected));
    }
  }
  return changes;
}

/// Loads a saved field's value, to reveal a protected one.
typedef SavedFieldLoader = Future<String?> Function(String fieldName);

/// Applies [update] to the current draft with [id]. Updates go through the
/// current list, so two edits between frames do not undo each other.
typedef CustomFieldUpdater =
    void Function(int id, CustomFieldDraft Function(CustomFieldDraft) update);

/// Rows for adding, editing, renaming, protecting and removing custom
/// fields.
class CustomFieldsEditor extends StatelessWidget {
  const CustomFieldsEditor({
    required this.drafts,
    required this.onChanged,
    required this.onAdd,
    required this.onRemove,
    this.loadSavedValue,
    super.key,
  });

  final List<CustomFieldDraft> drafts;
  final CustomFieldUpdater onChanged;
  final VoidCallback onAdd;
  final ValueChanged<CustomFieldDraft> onRemove;
  final SavedFieldLoader? loadSavedValue;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Custom fields',
          style: theme.typography.label.copyWith(
            color: theme.colors.foreground,
          ),
        ),
        for (final draft in drafts) ...<Widget>[
          const SizedBox(height: 10),
          _CustomFieldRow(
            key: ValueKey<int>(draft.id),
            draft: draft,
            nameError: customFieldNameError(draft, drafts),
            onChanged: onChanged,
            onRemove: () => onRemove(draft),
            loadSavedValue: loadSavedValue,
          ),
        ],
        const SizedBox(height: 10),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: MButton(
            variant: MButtonVariant.outline,
            size: MButtonSize.sm,
            onPressed: onAdd,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                MIcon(MIconData.plus, size: 14, excludeFromSemantics: true),
                SizedBox(width: 6),
                Text('Add field'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CustomFieldRow extends HookWidget {
  const _CustomFieldRow({
    required this.draft,
    required this.nameError,
    required this.onChanged,
    required this.onRemove,
    required this.loadSavedValue,
    super.key,
  });

  final CustomFieldDraft draft;
  final String? nameError;
  final CustomFieldUpdater onChanged;
  final VoidCallback onRemove;
  final SavedFieldLoader? loadSavedValue;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final valueController = useMemoized(() => MController<String>(draft.value));
    useEffect(() => valueController.dispose, const <Object?>[]);
    final revealed = useState(false);
    final loading = useState(false);
    // Only show a name error once the name has been typed in, or a new
    // blank row would open with one.
    final nameTouched = useState(!draft.isNew);
    // A row added from the form takes the focus, so typing goes into its
    // name. autofocus alone does nothing in a dialog that is already open.
    final nameFocus = useFocusNode();
    useEffect(() {
      if (draft.isNew && draft.name.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) nameFocus.requestFocus();
        });
      }
      return null;
    }, const <Object?>[]);

    final keepsSavedValue =
        draft.originallyProtected && !draft.valueTouched && !draft.isNew;
    final label = draft.name.trim().isEmpty ? 'field' : draft.name.trim();

    Future<void> toggleReveal() async {
      if (revealed.value) {
        revealed.value = false;
        return;
      }
      final loader = loadSavedValue;
      if (keepsSavedValue && valueController.value.isEmpty && loader != null) {
        loading.value = true;
        try {
          final saved = await loader(draft.originalName!);
          if (context.mounted && saved != null) {
            valueController.value = saved;
          }
        } catch (_) {
          if (context.mounted) {
            showMToast(
              context,
              builder: (_) => Text('$label could not be revealed.'),
              duration: const Duration(seconds: 2),
            );
          }
          return;
        } finally {
          if (context.mounted) loading.value = false;
        }
      }
      if (context.mounted) revealed.value = true;
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colors.border),
        borderRadius: BorderRadius.circular(theme.radius),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          MField(
            label: 'Name',
            errorText: nameTouched.value ? nameError : null,
            focusNode: nameFocus,
            spacing: 4,
            child: MTextField(
              initialValue: draft.name,
              semanticLabel: 'Field name',
              focusNode: nameFocus,
              error: nameTouched.value && nameError != null,
              onChanged: (value) {
                nameTouched.value = true;
                onChanged(draft.id, (current) => current.copyWith(name: value));
              },
            ),
          ),
          const SizedBox(height: 8),
          MField(
            label: 'Value',
            description: keepsSavedValue
                ? 'Leave this field unchanged to keep the saved value.'
                : null,
            spacing: 4,
            child: MTextField(
              controller: valueController,
              semanticLabel: '${_capitalized(label)} value',
              obscureText: draft.protected && !revealed.value,
              enabled: !loading.value,
              onChanged: (value) {
                onChanged(
                  draft.id,
                  (current) =>
                      current.copyWith(value: value, valueTouched: true),
                );
              },
              trailing: draft.protected
                  ? MIconButton(
                      icon: revealed.value ? MIconData.eyeOff : MIconData.eye,
                      label: revealed.value
                          ? 'Hide $label'
                          : loading.value
                          ? 'Loading $label'
                          : 'Reveal $label',
                      size: MButtonSize.sm,
                      onPressed: loading.value ? null : toggleReveal,
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              MCheckbox(
                initialValue: draft.protected,
                semanticLabel: 'Protect $label',
                onChanged: (value) {
                  onChanged(
                    draft.id,
                    (current) => current.copyWith(protected: value),
                  );
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ExcludeSemantics(
                  child: Text('Protected', style: theme.typography.body),
                ),
              ),
              MButton(
                variant: MButtonVariant.ghost,
                size: MButtonSize.sm,
                onPressed: onRemove,
                semanticLabel: 'Remove $label',
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _capitalized(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
