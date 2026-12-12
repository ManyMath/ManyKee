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
}) {
  return MWidgetsApp(
    home: MInputModalityScope(
      modality: modality,
      child: SizedBox(
        width: 320,
        height: 400,
        child: GroupTree(
          groups: _groups,
          selectedUuid: 'g1',
          onSelect: (group) => selected.add(group.uuid),
          onSelectRoot: () {},
          onAddGroup: (_) {},
          onRenameGroup: (_) {},
          onMoveGroup: (_) {},
          onDeleteGroup: (_) {},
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
}
