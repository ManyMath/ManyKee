import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:keepass_ui/keepass_ui.dart' show VaultEntry, VaultGroup;
import 'package:manyui/manyui.dart';

import '../merge/merge_page.dart';
import '../branding.dart';
import '../settings/settings_page.dart';
import '../state/manykee_vault_state.dart';
import '../state/vault_state_provider.dart';
import '../state/vault_sessions.dart';
import '../theme_toggle_button.dart';
import 'attachment_files.dart';
import 'confirm_dialog.dart';
import 'entry_detail.dart';
import 'entry_form_dialog.dart';
import 'entry_history_dialog.dart';
import 'entry_list.dart';
import 'group_name_dialog.dart';
import 'group_tree.dart';
import 'kdbx4_upgrade_dialog.dart';
import 'kdbx_save_path.dart';
import 'move_dialog.dart';
import 'save_password_dialog.dart';
import 'unsaved_changes_dialog.dart';
import 'vault_sessions_dialog.dart';

void _showActionError(BuildContext context, Object error, String action) {
  if (!context.mounted) return;
  showMToast(
    context,
    builder: (_) => Text(actionErrorMessage(action, error)),
    duration: const Duration(seconds: 4),
  );
}

/// The toast for a failed vault action: what failed and, when it is known
/// and useful, why. Raw engine errors stay out of it.
String actionErrorMessage(String action, Object error) {
  final raw = error.toString().toLowerCase();
  if (raw.contains('recycle bin is not enabled')) {
    return 'Could not $action. The Recycle Bin is turned off in this '
        'vault.';
  }
  // These are written by the app itself for the person using it.
  final message = switch (error) {
    // UnimplementedError is an UnsupportedError too.
    UnsupportedError(:final message?) => message,
    _ => null,
  };
  return message == null ? 'Could not $action.' : 'Could not $action. $message';
}

/// Bundles the vault-mutation handlers shared by the wide and narrow layouts,
/// so both can wire the same actions into [GroupTree]/[EntryList]/[EntryDetail]
/// without duplicating the dialog-orchestration logic.
class _VaultActions {
  _VaultActions(this.context, this.vault);

  final BuildContext context;
  final ManyKeeVaultState vault;

  /// Says that a KDBX 3.1 vault will be written as KDBX 4, before its first
  /// save. False if the user cancels.
  Future<bool> _confirmUpgrade() => confirmKdbx4Upgrade(
    context,
    needsUpgrade: vault.needsKdbx4Upgrade,
    name: vault.lastFilename,
  );

  /// Called only after [_confirmUpgrade] returned true.
  Future<void> _upgradeIfNeeded() async {
    if (vault.needsKdbx4Upgrade) await vault.upgradeToKdbx4();
  }

  Future<bool> saveChanges() async {
    if (!await _confirmUpgrade() || !context.mounted) return false;
    final password = await showSavePasswordDialog(context);
    if (password == null) return false;
    try {
      await _upgradeIfNeeded();
      await vault.saveDatabase(password: password);
      if (context.mounted) {
        showMToast(
          context,
          builder: (_) => const Text('Changes saved.'),
          duration: const Duration(seconds: 2),
        );
      }
      return true;
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'save the changes');
      return false;
    }
  }

  Future<void> saveCopyAs() async {
    if (!await _confirmUpgrade() || !context.mounted) return;
    if (kIsWeb) {
      final password = await showSavePasswordDialog(
        context,
        title: 'Save a copy',
        message: 'Enter the master password for the downloaded vault.',
      );
      if (password == null) return;
      try {
        await _upgradeIfNeeded();
        await vault.saveCopyAs(
          filePath: _copyFileName(vault.lastFilename),
          password: password,
        );
        if (context.mounted) {
          showMToast(
            context,
            builder: (_) => const Text('Vault copy downloaded.'),
            duration: const Duration(seconds: 2),
          );
        }
      } catch (error) {
        if (context.mounted) _showActionError(context, error, 'save a copy');
      }
      return;
    }

    final String? selectedPath;
    try {
      selectedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save a copy',
        fileName: _copyFileName(vault.lastFilename),
        type: FileType.custom,
        allowedExtensions: const <String>['kdbx'],
      );
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'save a copy');
      return;
    }
    if (selectedPath == null) return;
    if (!context.mounted) return;
    final copyPath = kdbxSavePath(selectedPath);
    final conflict = kdbxSaveConflict(
      selected: selectedPath,
      path: copyPath,
      openPaths: vault.openFilePaths,
    );
    if (conflict != null) {
      showMToast(
        context,
        builder: (_) => Text('Could not save a copy. $conflict'),
        duration: const Duration(seconds: 4),
      );
      return;
    }

    final password = await showSavePasswordDialog(
      context,
      title: 'Save a copy',
      message: 'Enter the master password for the copied vault.',
    );
    if (password == null) return;

    try {
      await _upgradeIfNeeded();
      await vault.saveCopyAs(filePath: copyPath, password: password);
      if (context.mounted) {
        showMToast(
          context,
          builder: (_) => const Text('Vault copy saved.'),
          duration: const Duration(seconds: 2),
        );
      }
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'save a copy');
    }
  }

  Future<void> discardAndLock() async {
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: vault.lastFilename == null
          ? 'Discard changes?'
          : "Discard changes to '${vault.lastFilename}'?",
      message:
          'Your unsaved changes will be lost and the vault will lock. '
          'This can\'t be undone.',
      submitLabel: 'Discard',
    );
    if (!confirmed) return;
    await vault.lock();
  }

  Future<void> lock() async {
    if (!vault.isDirty) {
      await vault.lock();
      return;
    }

    final action = await showUnsavedChangesDialog(
      context,
      name: vault.lastFilename,
    );
    if (action == null) return;
    switch (action) {
      case UnsavedChangesAction.save:
        if (await saveChanges()) {
          await vault.lock();
        }
        break;
      case UnsavedChangesAction.discard:
        await vault.lock();
        break;
    }
  }

  Future<void> createEntry() async {
    final groupUuid = vault.selectedGroup?.uuid ?? '';
    final result = await showEntryFormDialog(
      context,
      title: 'New entry',
      submitLabel: 'Create',
    );
    if (result == null) return;
    try {
      final entryUuid = await vault.createEntry(groupUuid);
      await vault.changeEntry(entryUuid, result.toChanges());
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'create the entry');
    }
  }

  Future<void> editEntry() async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    try {
      final fields = await vault.readEntryFields(entry.uuid);
      if (!context.mounted) return;
      final result = await showEntryFormDialog(
        context,
        title: 'Edit entry',
        submitLabel: 'Save',
        initialFields: fields,
        loadProtectedField: (fieldName) =>
            vault.readEntryField(entry.uuid, fieldName),
      );
      if (result == null) return;
      await vault.changeEntry(entry.uuid, result.toChanges());
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'save the entry');
    }
  }

  Future<void> showHistory() async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    final version = await showEntryHistoryDialog(
      context,
      entryName: _entryName(entry),
      loadVersions: () => vault.entryHistory(entry.uuid),
    );
    if (version == null || !context.mounted) return;
    final when = formatLocalTime(version.modified);
    final confirmed = await showMConfirmDialog(
      context,
      title: 'Restore the version from $when?',
      message:
          '${_entryName(entry)} will go back to how it was on $when. '
          'The current values stay in its history.',
      confirmLabel: 'Restore',
      maxWidth: 360,
    );
    if (!confirmed) return;
    try {
      await vault.restoreEntryVersion(entry.uuid, version.index);
      if (context.mounted) {
        _showDone(context, 'Restored the version from $when.');
      }
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'restore the version');
      }
    }
  }

  Future<void> downloadAttachment(String name) async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    try {
      final bytes = await vault.readAttachment(entry.uuid, name);
      if (bytes == null) throw StateError('missing attachment');
      final saved = await saveAttachmentFile(bytes, name);
      if (saved && context.mounted) {
        _showDone(context, kIsWeb ? 'Downloaded $name.' : 'Saved $name.');
      }
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'save the attachment');
      }
    }
  }

  Future<void> addAttachment(List<String> existingNames) async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    final PlatformFile file;
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Add attachment',
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      file = result.files.single;
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'add the attachment');
      }
      return;
    }
    final bytes = file.bytes;
    if (bytes == null) {
      if (context.mounted) {
        _showActionError(
          context,
          StateError('no data'),
          'read the chosen file',
        );
      }
      return;
    }
    if (!context.mounted) return;
    if (existingNames.contains(file.name)) {
      final replace = await showDeleteConfirmDialog(
        context,
        title: "Replace '${file.name}'?",
        message:
            '${_entryName(entry)} already has ${file.name}. The new file '
            'will replace it, and the entry\'s history keeps the old one.',
        submitLabel: 'Replace',
      );
      if (!replace) return;
    }
    try {
      await vault.setAttachment(entry.uuid, file.name, bytes);
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'add the attachment');
      }
    }
  }

  Future<void> removeAttachment(String name) async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: "Remove '$name'?",
      message:
          '$name will be removed from ${_entryName(entry)}. '
          'The entry\'s history keeps a copy.',
      submitLabel: 'Remove',
    );
    if (!confirmed) return;
    try {
      await vault.removeAttachment(entry.uuid, name);
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'remove the attachment');
      }
    }
  }

  Future<void> moveEntry() async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    final currentGroupUuid = vault.selectedGroup?.uuid ?? '';
    final targetGroupUuid = await showMoveDialog(
      context,
      title: 'Move entry',
      groups: vault.groups,
      initialGroupUuid: currentGroupUuid,
    );
    if (targetGroupUuid == null || targetGroupUuid == currentGroupUuid) {
      return;
    }
    try {
      await vault.moveEntry(entry.uuid, targetGroupUuid);
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'move the entry');
    }
  }

  Future<void> deleteEntry() async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    final name = _entryName(entry);
    final forGood =
        !vault.recycleBinEnabled || _entryInRecycleBin(vault, entry);
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: forGood
          ? '${_deleteTitle(entry)} for good?'
          : '${_deleteTitle(entry)}?',
      message: forGood
          ? '$name will be deleted for good. This can\'t be undone.'
          : '$name will move to the Recycle Bin, where you can restore '
                'it.',
    );
    if (!confirmed) return;
    try {
      if (forGood) {
        await vault.deleteEntryPermanently(entry.uuid);
      } else {
        await vault.deleteEntry(entry.uuid);
      }
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'delete the entry');
    }
  }

  Future<void> restoreEntry() async {
    final entry = vault.selectedEntry;
    if (entry == null) return;
    try {
      await vault.restoreEntry(entry.uuid);
      if (context.mounted) _showDone(context, 'Restored ${_entryName(entry)}.');
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'restore the entry');
      }
    }
  }

  Future<void> createGroup(VaultGroup? parent) async {
    final name = await showGroupNameDialog(
      context,
      title: 'New group',
      submitLabel: 'Create',
    );
    if (name == null) return;
    try {
      await vault.createGroup(parent?.uuid ?? '', name);
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'create the group');
    }
  }

  Future<void> renameGroup(VaultGroup group) async {
    final name = await showGroupNameDialog(
      context,
      title: 'Rename group',
      submitLabel: 'Rename',
      initialValue: group.name,
    );
    if (name == null || name == group.name) return;
    try {
      await vault.renameGroup(group.uuid, name);
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'rename the group');
    }
  }

  Future<void> moveGroup(VaultGroup group) async {
    final targetUuid = await showMoveDialog(
      context,
      title: 'Move group',
      groups: vault.groups,
      excludeUuid: group.uuid,
    );
    if (targetUuid == null) return;
    try {
      await vault.moveGroup(group.uuid, targetUuid);
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'move the group');
    }
  }

  Future<void> deleteGroup(VaultGroup group) async {
    final forGood = !vault.recycleBinEnabled;
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: forGood
          ? "Delete '${group.name}' for good?"
          : "Delete '${group.name}'?",
      message: forGood
          ? '${group.name} and everything in it will be deleted for good. '
                'This can\'t be undone.'
          : '${group.name} and everything in it will move to the Recycle '
                'Bin, where you can restore them.',
    );
    if (!confirmed) return;
    try {
      if (forGood) {
        await vault.deleteGroupPermanently(group.uuid);
      } else {
        await vault.deleteGroup(group.uuid);
      }
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'delete the group');
    }
  }

  Future<void> deleteGroupForGood(VaultGroup group) async {
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: "Delete '${group.name}' for good?",
      message:
          '${group.name} and everything in it will be deleted for good. '
          'This can\'t be undone.',
    );
    if (!confirmed) return;
    try {
      await vault.deleteGroupPermanently(group.uuid);
    } catch (error) {
      if (context.mounted) _showActionError(context, error, 'delete the group');
    }
  }

  Future<void> restoreGroup(VaultGroup group) async {
    try {
      await vault.restoreGroup(group.uuid);
      if (context.mounted) _showDone(context, 'Restored ${group.name}.');
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'restore the group');
      }
    }
  }

  Future<void> emptyRecycleBin(VaultGroup bin) async {
    final int entryCount;
    try {
      entryCount = await vault.countEntries(bin.uuid);
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'empty the Recycle Bin');
      }
      return;
    }
    if (!context.mounted) return;
    final contents = _binContents(entryCount, bin.children);
    if (contents == null) {
      _showDone(context, 'The Recycle Bin is already empty.');
      return;
    }
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: 'Empty the Recycle Bin?',
      message:
          '${contents[0].toUpperCase()}${contents.substring(1)} will be '
          'deleted for good. This can\'t be undone.',
      submitLabel: 'Empty',
    );
    if (!confirmed) return;
    try {
      await vault.emptyRecycleBin();
    } catch (error) {
      if (context.mounted) {
        _showActionError(context, error, 'empty the Recycle Bin');
      }
    }
  }
}

String _entryName(VaultEntry entry) =>
    entry.title.isEmpty || entry.titleProtected ? 'This entry' : entry.title;

/// "Delete 'Mail'" for a titled entry, "Delete this entry" otherwise.
String _deleteTitle(VaultEntry entry) =>
    entry.title.isEmpty || entry.titleProtected
    ? 'Delete this entry'
    : "Delete '${entry.title}'";

/// What emptying the bin deletes, as a sentence subject: "2 entries and the
/// group Old". Null when the bin is empty.
String? _binContents(int entryCount, List<VaultGroup> groups) {
  final parts = <String>[
    if (entryCount == 1)
      '1 entry'
    else if (entryCount > 1)
      '$entryCount entries',
    if (groups.length == 1)
      'the group ${groups.single.name}'
    else if (groups.length > 1 && groups.length <= 3)
      'the groups ${_joinNames(groups.map((group) => group.name).toList())}'
    else if (groups.length > 3)
      '${groups.length} groups',
  ];
  if (parts.isEmpty) return null;
  final subject = parts.join(' and ');
  if (groups.isEmpty) return subject;
  final inside = groups.length == 1 && entryCount == 0 ? 'it' : 'them';
  return '$subject, with everything in $inside,';
}

String _joinNames(List<String> names) => names.length == 2
    ? '${names[0]} and ${names[1]}'
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

void _showDone(BuildContext context, String message) {
  showMToast(
    context,
    builder: (_) => Text(message),
    duration: const Duration(seconds: 2),
  );
}

/// Which pane the stacked (narrow) layout is showing.
enum _NarrowPane { groups, entries, detail }

/// Read-only vault browser: group tree, entry list, entry detail.
///
/// Adapts from a resizable three-pane desktop workbench to a two-pane tablet
/// layout and stacked navigation on phones.
class VaultPage extends HookConsumerWidget {
  const VaultPage({super.key});

  static const double _wideBreakpoint = 1100;
  static const double _mediumBreakpoint = 680;

  /// MAppHeader's default compact breakpoint. Below it the Lock and Save
  /// buttons shrink so the header keeps to one row.
  static const double _compactHeaderWidth = 640;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultStateProvider);
    final sessions = ref.watch(vaultSessionsControllerProvider);
    final narrowPane = useState(
      vault.groups.isEmpty ? _NarrowPane.entries : _NarrowPane.groups,
    );
    final mediumShowsGroups = useState(vault.groups.isNotEmpty);
    final actions = _VaultActions(context, vault);

    final filename = vault.lastFilename;
    final compactHeader =
        MediaQuery.sizeOf(context).width < _compactHeaderWidth;
    final currentFilePath = vault.lastFilePath;

    return MScaffold(
      header: MAppHeader(
        leading: const ManyKeeMark(),
        title: 'ManyKee',
        subtitle: filename,
        // Tighter gaps on phones keep the mark, name, status and actions on
        // one row with a pointer, and the "Unsaved" badge whole. The icon
        // buttons carry their own padding, so 2 px between them is enough.
        spacing: compactHeader ? 8 : 12,
        actionSpacing: compactHeader ? 2 : 8,
        status: vault.isDirty
            ? const MBadge(
                variant: MBadgeVariant.secondary,
                child: Text('Unsaved · auto-lock paused'),
              )
            : null,
        compactStatus: vault.isDirty
            ? const MBadge(
                variant: MBadgeVariant.secondary,
                child: Text('Unsaved'),
              )
            : null,
        actions: _vaultHeaderActions(
          isDirty: vault.isDirty,
          canMerge: vault.supportsDatabaseMerge && currentFilePath != null,
          compact: compactHeader,
          onSave: actions.saveChanges,
          onSaveCopy: actions.saveCopyAs,
          onDiscard: actions.discardAndLock,
          onMerge: !vault.supportsDatabaseMerge || currentFilePath == null
              ? null
              : () => showMergeDatabasesPage(
                  context,
                  currentFilePath: currentFilePath,
                  currentFileBytes: vault.lastFileBytes,
                ),
          onDatabases: sessions == null
              ? null
              : () => showVaultSessionsDialog(context, sessions),
          databaseCount: sessions?.sessionCount ?? 1,
          onSettings: () => showSettingsPage(context),
          onLock: actions.lock,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= _wideBreakpoint) {
            return _WideLayout(narrowPane: narrowPane);
          }
          if (constraints.maxWidth >= _mediumBreakpoint) {
            return _MediumLayout(
              narrowPane: narrowPane,
              showsGroups: mediumShowsGroups,
            );
          }
          return _NarrowLayout(pane: narrowPane);
        },
      ),
    );
  }
}

List<Widget> _vaultHeaderActions({
  required bool isDirty,
  required bool canMerge,
  required bool compact,
  required VoidCallback onSave,
  required VoidCallback onSaveCopy,
  required VoidCallback onDiscard,
  required VoidCallback? onMerge,
  required VoidCallback? onDatabases,
  required int databaseCount,
  required VoidCallback onSettings,
  required VoidCallback onLock,
}) {
  return <Widget>[
    _VaultHeaderMenu(
      isDirty: isDirty,
      canMerge: canMerge,
      databaseCount: databaseCount,
      onSaveCopy: onSaveCopy,
      onDiscard: onDiscard,
      onMerge: onMerge,
      onDatabases: onDatabases,
      onSettings: onSettings,
    ),
    if (isDirty)
      MButton(
        size: MButtonSize.sm,
        onPressed: onSave,
        semanticLabel: 'Save changes',
        child: Text(compact ? 'Save' : 'Save changes'),
      ),
    const ThemeToggleButton(),
    if (compact)
      MIconButton(icon: MIconData.lock, label: 'Lock', onPressed: onLock)
    else
      MButton(
        variant: MButtonVariant.outline,
        onPressed: onLock,
        child: const Text('Lock'),
      ),
  ];
}

class _VaultHeaderMenu extends HookWidget {
  const _VaultHeaderMenu({
    required this.isDirty,
    required this.canMerge,
    required this.databaseCount,
    required this.onSaveCopy,
    required this.onDiscard,
    required this.onMerge,
    required this.onDatabases,
    required this.onSettings,
  });

  final bool isDirty;
  final bool canMerge;
  final int databaseCount;
  final VoidCallback onSaveCopy;
  final VoidCallback onDiscard;
  final VoidCallback? onMerge;
  final VoidCallback? onDatabases;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final controller = useMemoized(MPopoverController.new);
    useEffect(() => controller.dispose, const <Object?>[]);

    void run(VoidCallback callback) {
      controller.close();
      callback();
    }

    return MPopover(
      controller: controller,
      semanticLabel: 'Vault actions',
      popoverBuilder: (context, close) => SizedBox(
        width: 220,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _HeaderMenuAction(
              label: 'Save a copy…',
              onPressed: () => run(onSaveCopy),
            ),
            if (canMerge && onMerge != null)
              _HeaderMenuAction(
                label: 'Merge vaults…',
                onPressed: () => run(onMerge!),
              ),
            if (onDatabases != null)
              _HeaderMenuAction(
                label: databaseCount > 1 ? 'Vaults ($databaseCount)' : 'Vaults',
                onPressed: () => run(onDatabases!),
              ),
            _HeaderMenuAction(
              label: 'Settings',
              onPressed: () => run(onSettings),
            ),
            if (isDirty)
              _HeaderMenuAction(
                label: 'Discard changes',
                destructive: true,
                onPressed: () => run(onDiscard),
              ),
          ],
        ),
      ),
      child: MIconButton(
        icon: MIconData.moreHorizontal,
        label: 'Vault actions',
        onPressed: controller.toggle,
      ),
    );
  }
}

class _HeaderMenuAction extends StatelessWidget {
  const _HeaderMenuAction({
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    return MButton(
      variant: destructive
          ? MButtonVariant.destructiveGhost
          : MButtonVariant.ghost,
      onPressed: onPressed,
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}

String _copyFileName(String? filename) {
  final value = filename == null || filename.trim().isEmpty
      ? 'vault.kdbx'
      : filename.split(RegExp(r'[/\\]')).last;
  if (value.toLowerCase().endsWith('.kdbx')) {
    return '${value.substring(0, value.length - 5)} copy.kdbx';
  }
  return '$value copy.kdbx';
}

List<VaultEntry> _visibleEntries(ManyKeeVaultState vault) =>
    vault.searchQuery.trim().isEmpty ? vault.entries : vault.searchResults;

final Expando<int> _entryNavigationGenerations = Expando<int>(
  'entry navigation generation',
);

Future<void> _selectEntryInOwningGroup(
  ManyKeeVaultState vault,
  VaultEntry entry,
) async {
  final generation = (_entryNavigationGenerations[vault] ?? 0) + 1;
  _entryNavigationGenerations[vault] = generation;
  vault.cancelPendingGroupSelection();
  final targetGroupUuid = entry.groupUuid;
  final currentGroupUuid = vault.selectedGroup?.uuid ?? '';
  if (targetGroupUuid != null && targetGroupUuid != currentGroupUuid) {
    if (targetGroupUuid.isEmpty) {
      await vault.selectRoot();
    } else {
      final group = _findGroup(vault.groups, targetGroupUuid);
      if (group == null) return;
      await vault.selectGroup(group);
    }
  }
  if (_entryNavigationGenerations[vault] != generation) return;
  vault.selectEntry(entry);
}

VaultGroup? _findGroup(List<VaultGroup> groups, String uuid) {
  for (final group in groups) {
    if (group.uuid == uuid) return group;
    final child = _findGroup(group.children, uuid);
    if (child != null) return child;
  }
  return null;
}

String _entryPaneTitle(ManyKeeVaultState vault) {
  if (vault.searchQuery.trim().isNotEmpty) return 'Search results';
  return vault.selectedGroup?.name ?? 'Vault root';
}

/// The Recycle Bin and every group inside it.
Set<String> _recycleBinGroupUuids(ManyKeeVaultState vault) {
  final binUuid = vault.recycleBinUuid;
  final bin = binUuid == null ? null : _findGroup(vault.groups, binUuid);
  final uuids = <String>{};
  void collect(VaultGroup group) {
    uuids.add(group.uuid);
    group.children.forEach(collect);
  }

  if (bin != null) collect(bin);
  return uuids;
}

bool _entryInRecycleBin(ManyKeeVaultState vault, VaultEntry entry) {
  final groupUuid = entry.groupUuid ?? vault.selectedGroup?.uuid;
  return groupUuid != null && _recycleBinGroupUuids(vault).contains(groupUuid);
}

/// Whether the entry pane shows a group in the Recycle Bin, where new
/// entries do not belong.
bool _browsingRecycleBin(ManyKeeVaultState vault) {
  final group = vault.selectedGroup;
  return vault.searchQuery.trim().isEmpty &&
      group != null &&
      _recycleBinGroupUuids(vault).contains(group.uuid);
}

/// The group tree with the vault's actions wired in. [onSelected] runs
/// after a group or the root is selected, to switch panes.
Widget _groupTree(
  ManyKeeVaultState vault,
  _VaultActions actions, {
  VoidCallback? onSelected,
}) {
  return GroupTree(
    groups: vault.groups,
    selectedUuid: vault.selectedGroup?.uuid,
    rootSelected: vault.selectedGroup == null,
    onSelectRoot: () {
      vault.clearSearch();
      vault.selectRoot();
      onSelected?.call();
    },
    onSelect: (group) {
      vault.clearSearch();
      vault.selectGroup(group);
      onSelected?.call();
    },
    onAddGroup: actions.createGroup,
    onRenameGroup: actions.renameGroup,
    onMoveGroup: actions.moveGroup,
    onDeleteGroup: actions.deleteGroup,
    onRestoreGroup: actions.restoreGroup,
    onDeleteGroupForGood: actions.deleteGroupForGood,
    onEmptyRecycleBin: actions.emptyRecycleBin,
    recycleBinUuid: vault.recycleBinUuid,
  );
}

/// The selected entry's detail with the vault's actions wired in.
Widget _entryDetail(
  ManyKeeVaultState vault,
  _VaultActions actions,
  VaultEntry entry,
) {
  final inBin = _entryInRecycleBin(vault, entry);
  return EntryDetail(
    // The state reloads entries after every change and points the selection
    // at the new object, so keying on the object reloads the detail too.
    key: ValueKey<(Object, VaultEntry)>((_sessionIdentity(vault), entry)),
    entry: entry,
    sessionIdentity: _sessionIdentity(vault),
    onEditEntry: actions.editEntry,
    onShowHistory: actions.showHistory,
    onMoveEntry: actions.moveEntry,
    onDownloadAttachment: actions.downloadAttachment,
    onAddAttachment: actions.addAttachment,
    onRemoveAttachment: actions.removeAttachment,
    onRestoreEntry: inBin ? actions.restoreEntry : null,
    onDeleteEntry: actions.deleteEntry,
    deletesForGood: inBin || !vault.recycleBinEnabled,
  );
}

Object _sessionIdentity(ManyKeeVaultState vault) =>
    vault is VaultSessionsController ? vault.activeVault : vault;

class _WideLayout extends ConsumerWidget {
  const _WideLayout({required this.narrowPane});

  /// Kept in sync so shrinking the window lands on a sensible pane.
  final ValueNotifier<_NarrowPane> narrowPane;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultStateProvider);
    final actions = _VaultActions(context, vault);

    return MResizable(
      semanticLabel: 'Vault workspace panes',
      initialSizes: const <double>[0.22, 0.3, 0.48],
      children: <MResizableChild>[
        MResizableChild(
          id: 'groups',
          minSize: 0.16,
          maxSize: 0.36,
          child: _groupTree(
            vault,
            actions,
            onSelected: () => narrowPane.value = _NarrowPane.entries,
          ),
        ),
        MResizableChild(
          id: 'entries',
          minSize: 0.22,
          maxSize: 0.5,
          child: EntryList(
            entries: _visibleEntries(vault),
            selectedUuid: vault.selectedEntry?.uuid,
            title: _entryPaneTitle(vault),
            searchQuery: vault.searchQuery,
            searchIndexReady: vault.allEntriesCached,
            onSearchChanged: vault.search,
            onSelect: (entry) async {
              narrowPane.value = _NarrowPane.detail;
              await _selectEntryInOwningGroup(vault, entry);
            },
            onCreateEntry: _browsingRecycleBin(vault)
                ? null
                : actions.createEntry,
          ),
        ),
        MResizableChild(
          id: 'detail',
          minSize: 0.28,
          child: vault.selectedEntry == null
              ? const _EmptyDetail()
              : _entryDetail(vault, actions, vault.selectedEntry!),
        ),
      ],
    );
  }
}

class _MediumLayout extends ConsumerWidget {
  const _MediumLayout({required this.narrowPane, required this.showsGroups});

  final ValueNotifier<_NarrowPane> narrowPane;
  final ValueNotifier<bool> showsGroups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultStateProvider);
    final actions = _VaultActions(context, vault);

    final entryList = EntryList(
      entries: _visibleEntries(vault),
      selectedUuid: vault.selectedEntry?.uuid,
      title: _entryPaneTitle(vault),
      searchQuery: vault.searchQuery,
      searchIndexReady: vault.allEntriesCached,
      onSearchChanged: vault.search,
      onShowGroups: showsGroups.value ? null : () => showsGroups.value = true,
      onSelect: (entry) async {
        narrowPane.value = _NarrowPane.detail;
        await _selectEntryInOwningGroup(vault, entry);
        showsGroups.value = false;
      },
      onCreateEntry: _browsingRecycleBin(vault) ? null : actions.createEntry,
    );

    if (showsGroups.value) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(width: 280, child: _groupTree(vault, actions)),
          const MDivider(orientation: MDividerOrientation.vertical),
          Expanded(child: entryList),
        ],
      );
    }

    return MResizable(
      semanticLabel: 'Entries and entry detail panes',
      initialSizes: const <double>[0.4, 0.6],
      children: <MResizableChild>[
        MResizableChild(
          id: 'entries',
          minSize: 0.32,
          maxSize: 0.58,
          child: entryList,
        ),
        MResizableChild(
          id: 'detail',
          minSize: 0.42,
          child: vault.selectedEntry == null
              ? const _EmptyDetail()
              : _entryDetail(vault, actions, vault.selectedEntry!),
        ),
      ],
    );
  }
}

class _NarrowLayout extends ConsumerWidget {
  const _NarrowLayout({required this.pane});

  final ValueNotifier<_NarrowPane> pane;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultStateProvider);
    final actions = _VaultActions(context, vault);

    switch (pane.value) {
      case _NarrowPane.groups:
        return _groupTree(
          vault,
          actions,
          onSelected: () => pane.value = _NarrowPane.entries,
        );
      case _NarrowPane.entries:
        return EntryList(
          entries: _visibleEntries(vault),
          selectedUuid: vault.selectedEntry?.uuid,
          title: _entryPaneTitle(vault),
          searchQuery: vault.searchQuery,
          searchIndexReady: vault.allEntriesCached,
          onSearchChanged: vault.search,
          onShowGroups: () => pane.value = _NarrowPane.groups,
          onSelect: (entry) async {
            await _selectEntryInOwningGroup(vault, entry);
            pane.value = _NarrowPane.detail;
          },
          onCreateEntry: _browsingRecycleBin(vault)
              ? null
              : actions.createEntry,
        );
      case _NarrowPane.detail:
        final entry = vault.selectedEntry;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // The bar names the list that Back returns to. The entry's own
            // title is the heading directly below.
            _BackBar(
              label: _entryPaneTitle(vault),
              onBack: () => pane.value = _NarrowPane.entries,
            ),
            const MDivider(),
            Expanded(
              child: entry == null
                  ? const _EmptyDetail()
                  : _entryDetail(vault, actions, entry),
            ),
          ],
        );
    }
  }
}

class _BackBar extends StatelessWidget {
  const _BackBar({required this.label, required this.onBack});

  final String label;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: <Widget>[
          MIconButton(
            icon: MIconData.chevronLeft,
            label: 'Back',
            size: MButtonSize.sm,
            onPressed: onBack,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: theme.typography.body,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyDetail extends StatelessWidget {
  const _EmptyDetail();

  @override
  Widget build(BuildContext context) {
    return const Center(child: MEmptyState(title: 'Select an entry'));
  }
}
