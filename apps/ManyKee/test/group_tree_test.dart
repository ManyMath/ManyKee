import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepass_ui/keepass_ui.dart' show VaultGroup;
import 'package:manyui/manyui.dart';
import 'package:manykee/src/vault/group_tree.dart';

final _groups = <VaultGroup>[
  VaultGroup(uuid: 'g1', name: 'Personal'),
  VaultGroup(uuid: 'g2', name: 'Banking'),
];

Widget _tree({
  required List<String> selected,
  MInputModality modality = MInputModality.mouse,
  List<VaultGroup>? groups,
  String? recycleBinUuid,
  List<String>? calls,
}) {
  return MWidgetsApp(
    home: MInputModalityScope(
      modality: modality,
      child: SizedBox(
        width: 320,
        height: 400,
        child: GroupTree(
          groups: groups ?? _groups,
          selectedUuid: 'g1',
          recycleBinUuid: recycleBinUuid,
          onSelect: (group) => selected.add(group.uuid),
          onSelectRoot: () {},
          onAddGroup: (_) {},
          onRenameGroup: (_) {},
          onMoveGroup: (_) {},
          onDeleteGroup: (_) {},
          onRestoreGroup: (group) => calls?.add('restore ${group.uuid}'),
          onDeleteGroupForGood: (group) => calls?.add('purge ${group.uuid}'),
          onEmptyRecycleBin: (group) => calls?.add('empty ${group.uuid}'),
        ),
      ),
    ),
  );
}

void main() {
  for (final modality in <MInputModality>[
    MInputModality.mouse,
    MInputModality.touch,
  ]) {
    testWidgets('one ${modality.name} tap on a group menu opens it '
        'without opening the group', (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(_tree(selected: selected, modality: modality));

      await tester.tap(find.bySemanticsLabel('Actions for Banking').last);
      await tester.pumpAndSettle();

      expect(find.text('Rename group'), findsOneWidget);
      expect(selected, isEmpty);
    });
  }

  testWidgets('destructive group menu rows are quiet', (tester) async {
    await tester.pumpWidget(_tree(selected: <String>[]));
    await tester.tap(find.bySemanticsLabel('Actions for Banking').last);
    await tester.pumpAndSettle();

    MButtonVariant variant(String label) =>
        tester.widget<MButton>(find.widgetWithText(MButton, label)).variant;
    expect(variant('Rename group'), MButtonVariant.ghost);
    expect(variant('Delete group'), MButtonVariant.destructiveGhost);
  });

  testWidgets('group row actions are separate controls for screen readers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_tree(selected: <String>[]));

    // Each action is its own button, not hidden inside the row's label, so
    // assistive technology (and Flutter web, which routes clicks through the
    // semantics tree) can reach it.
    final menu = tester.getSemantics(
      find.bySemanticsLabel('Actions for Banking').last,
    );
    expect(menu.flagsCollection.isButton, isTrue);
    final add = tester.getSemantics(
      find.bySemanticsLabel('New subgroup in Banking'),
    );
    expect(add.flagsCollection.isButton, isTrue);
    // The row is its own node: its label and tooltip are its name alone.
    final row = tester.getSemantics(find.bySemanticsLabel('Banking'));
    expect(row.label, 'Banking');
    expect(row.tooltip, isEmpty);
    handle.dispose();
  });

  testWidgets('group row actions are full-size touch targets on touch', (
    tester,
  ) async {
    await tester.pumpWidget(
      _tree(selected: <String>[], modality: MInputModality.touch),
    );

    final size = tester.getSize(
      find
          .ancestor(
            of: find.bySemanticsLabel('Actions for Banking').last,
            matching: find.byType(MButton),
          )
          .first,
    );
    expect(size.width, greaterThanOrEqualTo(44));
    expect(size.height, greaterThanOrEqualTo(44));
  });

  testWidgets('the Recycle Bin offers only what makes sense there', (
    tester,
  ) async {
    final groups = <VaultGroup>[
      VaultGroup(uuid: 'g1', name: 'Personal'),
      VaultGroup(
        uuid: 'bin',
        name: 'Recycle Bin',
        children: <VaultGroup>[VaultGroup(uuid: 'old', name: 'Old stuff')],
      ),
    ];
    final calls = <String>[];
    await tester.pumpWidget(
      _tree(
        selected: <String>[],
        groups: groups,
        recycleBinUuid: 'bin',
        calls: calls,
      ),
    );

    // Ordinary groups keep every action, and nothing bin-only.
    expect(find.bySemanticsLabel('New subgroup in Personal'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Actions for Personal').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete group'), findsOneWidget);
    expect(find.text('Restore group'), findsNothing);
    expect(find.text('Delete for good'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    // Nothing is created in the bin or in the groups inside it.
    expect(find.bySemanticsLabel('New subgroup in Recycle Bin'), findsNothing);
    expect(find.bySemanticsLabel('New subgroup in Old stuff'), findsNothing);

    // The bin itself can only be emptied.
    await tester.tap(find.bySemanticsLabel('Actions for Recycle Bin').last);
    await tester.pumpAndSettle();
    expect(find.text('Rename group'), findsNothing);
    expect(find.text('Move group'), findsNothing);
    expect(find.text('Delete group'), findsNothing);
    await tester.tap(find.text('Empty Recycle Bin'));
    await tester.pumpAndSettle();

    // A group in the bin can be restored, moved out or deleted for good.
    await tester.tap(find.bySemanticsLabel('Actions for Old stuff').last);
    await tester.pumpAndSettle();
    expect(find.text('Move group'), findsOneWidget);
    expect(find.text('Rename group'), findsNothing);
    expect(find.text('Delete group'), findsNothing);
    await tester.tap(find.text('Restore group'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Actions for Old stuff').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for good'));
    await tester.pumpAndSettle();

    expect(calls, <String>['empty bin', 'restore old', 'purge old']);
  });
}
