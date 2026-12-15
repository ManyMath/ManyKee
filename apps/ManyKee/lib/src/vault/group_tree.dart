import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:keepass_ui/keepass_ui.dart' show VaultGroup;
import 'package:manyui/manyui.dart';

/// Indented, expandable group tree built from [VaultGroup]s.
class GroupTree extends HookWidget {
  const GroupTree({
    required this.groups,
    required this.selectedUuid,
    required this.onSelect,
    this.rootSelected = false,
    this.onSelectRoot,
    this.onAddGroup,
    this.onRenameGroup,
    this.onMoveGroup,
    this.onDeleteGroup,
    this.onRestoreGroup,
    this.onDeleteGroupForGood,
    this.onEmptyRecycleBin,
    this.recycleBinUuid,
    super.key,
  });

  final List<VaultGroup> groups;
  final String? selectedUuid;
  final ValueChanged<VaultGroup> onSelect;
  final bool rootSelected;
  final VoidCallback? onSelectRoot;

  /// Called with the group under which a new child group should be created,
  /// or null to add a top-level group.
  final ValueChanged<VaultGroup?>? onAddGroup;
  final ValueChanged<VaultGroup>? onRenameGroup;
  final ValueChanged<VaultGroup>? onMoveGroup;
  final ValueChanged<VaultGroup>? onDeleteGroup;

  /// For groups in the Recycle Bin: move back to where it was deleted from.
  final ValueChanged<VaultGroup>? onRestoreGroup;

  /// For groups in the Recycle Bin: delete for good.
  final ValueChanged<VaultGroup>? onDeleteGroupForGood;

  /// For the Recycle Bin itself: delete everything in it for good.
  final ValueChanged<VaultGroup>? onEmptyRecycleBin;

  /// The Recycle Bin group, if the database has one. The bin and the groups
  /// in it get only the actions that make sense there: nothing can be
  /// created or renamed in them, groups in it can be restored, moved or
  /// deleted for good, and the bin itself can be emptied.
  final String? recycleBinUuid;

  @override
  Widget build(BuildContext context) {
    final collapsed = useState(const <String>{});

    void toggle(String uuid) {
      final next = Set<String>.of(collapsed.value);
      if (!next.remove(uuid)) {
        next.add(uuid);
      }
      collapsed.value = next;
    }

    final rows = <Widget>[];
    void addGroup(VaultGroup group, int depth, {required bool inBin}) {
      final isBin = group.uuid == recycleBinUuid;
      final ordinary = !isBin && !inBin;
      rows.add(
        _GroupRow(
          group: group,
          depth: depth,
          selected: group.uuid == selectedUuid,
          expanded: !collapsed.value.contains(group.uuid),
          onTap: () => onSelect(group),
          onToggle: group.children.isEmpty ? null : () => toggle(group.uuid),
          onAddSubgroup: onAddGroup == null || !ordinary
              ? null
              : () => onAddGroup!(group),
          onRename: onRenameGroup == null || !ordinary
              ? null
              : () => onRenameGroup!(group),
          // Moving a group out of the bin is how it comes back.
          onMove: onMoveGroup == null || isBin
              ? null
              : () => onMoveGroup!(group),
          onDelete: onDeleteGroup == null || !ordinary
              ? null
              : () => onDeleteGroup!(group),
          onRestore: onRestoreGroup == null || !inBin
              ? null
              : () => onRestoreGroup!(group),
          onDeleteForGood: onDeleteGroupForGood == null || !inBin
              ? null
              : () => onDeleteGroupForGood!(group),
          onEmpty: onEmptyRecycleBin == null || !isBin
              ? null
              : () => onEmptyRecycleBin!(group),
        ),
      );
      if (!collapsed.value.contains(group.uuid)) {
        for (final child in group.children) {
          addGroup(child, depth + 1, inBin: inBin || isBin);
        }
      }
    }

    for (final group in groups) {
      addGroup(group, 0, inBin: false);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Groups',
                  style: MTheme.of(context).typography.title,
                ),
              ),
              if (onAddGroup != null)
                MIconButton(
                  icon: MIconData.plus,
                  label: 'New group',
                  size: MButtonSize.sm,
                  onPressed: () => onAddGroup!(null),
                ),
            ],
          ),
        ),
        const MDivider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: <Widget>[
              if (onSelectRoot != null)
                MListTile(
                  leading: const MIcon(
                    MIconData.home,
                    size: 16,
                    excludeFromSemantics: true,
                  ),
                  title: const Text('Vault root'),
                  selected: rootSelected,
                  semanticLabel: 'Vault root',
                  onTap: onSelectRoot,
                ),
              ...rows,
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupRow extends HookWidget {
  const _GroupRow({
    required this.group,
    required this.depth,
    required this.selected,
    required this.expanded,
    required this.onTap,
    required this.onToggle,
    this.onAddSubgroup,
    this.onRename,
    this.onMove,
    this.onDelete,
    this.onRestore,
    this.onDeleteForGood,
    this.onEmpty,
  });

  final VaultGroup group;
  final int depth;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;
  final VoidCallback? onToggle;
  final VoidCallback? onAddSubgroup;
  final VoidCallback? onRename;
  final VoidCallback? onMove;
  final VoidCallback? onDelete;
  final VoidCallback? onRestore;
  final VoidCallback? onDeleteForGood;
  final VoidCallback? onEmpty;

  bool get _hasMenu =>
      onRename != null ||
      onMove != null ||
      onDelete != null ||
      onRestore != null ||
      onDeleteForGood != null ||
      onEmpty != null;

  bool get _hasActions => onAddSubgroup != null || _hasMenu;

  @override
  Widget build(BuildContext context) {
    if (!_hasActions) {
      return MTreeListTile(
        title: Text(group.name, overflow: TextOverflow.ellipsis),
        depth: depth,
        selected: selected,
        expanded: expanded,
        semanticLabel: group.name,
        onTap: onTap,
        onToggle: onToggle,
      );
    }

    // The buttons sit on top of the row, not inside it. Inside, the row's
    // semantics hid them, so screen readers could not reach them and Flutter
    // web sent a click on "..." to the row, which opened the group.
    final touch =
        MInputModalityScope.resolve(context, null) == MInputModality.touch;
    final buttonSize = touch ? MButtonSize.md : MButtonSize.xs;
    final buttonEdge = touch ? 44.0 : 24.0;
    final hasMenu = _hasMenu;
    final buttonCount = (onAddSubgroup != null ? 1 : 0) + (hasMenu ? 1 : 0);

    return Stack(
      children: <Widget>[
        // Separate nodes, or the + button's tooltip merges into the row's
        // name.
        Semantics(
          container: true,
          child: MTreeListTile(
            // Keep the row as tall as its buttons and the name clear of them.
            title: Container(
              constraints: BoxConstraints(minHeight: buttonEdge),
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsetsDirectional.only(
                end: buttonCount * buttonEdge,
              ),
              child: Text(group.name, overflow: TextOverflow.ellipsis),
            ),
            style: touch
                ? const MListTileStyleDelta(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  )
                : null,
            depth: depth,
            selected: selected,
            expanded: expanded,
            semanticLabel: group.name,
            onTap: onTap,
            onToggle: onToggle,
          ),
        ),
        PositionedDirectional(
          top: 0,
          bottom: 0,
          end: 12,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (onAddSubgroup != null)
                Semantics(
                  container: true,
                  child: MIconButton(
                    icon: MIconData.plus,
                    label: 'New subgroup in ${group.name}',
                    size: buttonSize,
                    onPressed: onAddSubgroup,
                  ),
                ),
              if (hasMenu)
                _GroupOverflowButton(
                  groupName: group.name,
                  size: buttonSize,
                  onRename: onRename,
                  onMove: onMove,
                  onDelete: onDelete,
                  onRestore: onRestore,
                  onDeleteForGood: onDeleteForGood,
                  onEmpty: onEmpty,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupOverflowButton extends HookWidget {
  const _GroupOverflowButton({
    required this.groupName,
    required this.size,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
    required this.onRestore,
    required this.onDeleteForGood,
    required this.onEmpty,
  });

  final String groupName;
  final MButtonSize size;
  final VoidCallback? onRename;
  final VoidCallback? onMove;
  final VoidCallback? onDelete;
  final VoidCallback? onRestore;
  final VoidCallback? onDeleteForGood;
  final VoidCallback? onEmpty;

  @override
  Widget build(BuildContext context) {
    final controller = useMemoized(MPopoverController.new);
    useEffect(() => controller.dispose, const <Object?>[]);

    return MPopover(
      controller: controller,
      semanticLabel: 'Actions for $groupName',
      popoverBuilder: (context, close) => SizedBox(
        width: 190,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (onRestore != null)
              _MenuAction(
                label: 'Restore group',
                onPressed: () {
                  close();
                  onRestore!();
                },
              ),
            if (onRename != null)
              _MenuAction(
                label: 'Rename group',
                onPressed: () {
                  close();
                  onRename!();
                },
              ),
            if (onMove != null)
              _MenuAction(
                label: 'Move group',
                onPressed: () {
                  close();
                  onMove!();
                },
              ),
            if (onDelete != null)
              _MenuAction(
                label: 'Delete group',
                destructive: true,
                onPressed: () {
                  close();
                  onDelete!();
                },
              ),
            if (onDeleteForGood != null)
              _MenuAction(
                label: 'Delete for good',
                destructive: true,
                onPressed: () {
                  close();
                  onDeleteForGood!();
                },
              ),
            if (onEmpty != null)
              _MenuAction(
                label: 'Empty Recycle Bin',
                destructive: true,
                onPressed: () {
                  close();
                  onEmpty!();
                },
              ),
          ],
        ),
      ),
      child: MIconButton(
        icon: MIconData.moreHorizontal,
        label: 'Actions for $groupName',
        size: size,
        onPressed: controller.toggle,
      ),
    );
  }
}

class _MenuAction extends StatelessWidget {
  const _MenuAction({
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
      variant: destructive ? MButtonVariant.destructive : MButtonVariant.ghost,
      onPressed: onPressed,
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}
