import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manyui/manyui.dart';
import 'package:manykee/src/branding.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'unlock_page_test.dart' show FakeVaultState, appWith;

Future<void> _openDirtyVault(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final state = FakeVaultState(initialFilePath: '/tmp/Personal vault.kdbx');
  await tester.pumpWidget(appWith(state));
  await tester.tap(find.byType(MTextField));
  await tester.pump();
  await tester.enterText(find.byType(EditableText), 'correct');
  await tester.pump();
  await tester.tap(find.text('Unlock'));
  await tester.pump();
  await tester.pump();
  state.makeDirty();
  await tester.pump();
}

Finder _iconButton(String label) => find.byWidgetPredicate(
  (widget) => widget is MIconButton && widget.label == label,
);

void main() {
  // Measure text the way the web build draws it: the theme's families are
  // not on the web, so text falls through to the bundled Roboto.
  setUpAll(() async {
    final bytes = File('fonts/roboto/Roboto-Regular.ttf').readAsBytesSync();
    final loader = FontLoader('Avenir Next')
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('on a 390 px phone the name stays whole and the actions move '
      'down together', (tester) async {
    // Tests run as Android, so the buttons are 44 px touch targets.
    await _openDirtyVault(tester, 390);
    final header = find.byType(MAppHeader);
    final name = tester.getRect(
      find.descendant(of: header, matching: find.text('ManyKee')),
    );
    final mark = tester.getRect(find.byType(ManyKeeMark));
    expect(name.center.dy, moreOrLessEquals(mark.center.dy, epsilon: 4));
    final second = tester
        .getCenter(find.descendant(of: header, matching: find.text('Unsaved')))
        .dy;
    for (final label in <String>['Vault actions', 'Use dark theme', 'Lock']) {
      final dy = tester.getCenter(_iconButton(label)).dy;
      expect(dy, greaterThan(mark.bottom), reason: label);
      expect(dy, moreOrLessEquals(second, epsilon: 14), reason: label);
    }
  });

  testWidgets('the wide header names its actions in full', (tester) async {
    await _openDirtyVault(tester, 1440);

    expect(find.byType(ManyKeeMark), findsOneWidget);
    expect(find.text('Unsaved · auto-lock paused'), findsOneWidget);
    expect(find.widgetWithText(MButton, 'Save changes'), findsOneWidget);
    expect(find.widgetWithText(MButton, 'Lock'), findsOneWidget);
  });
}
