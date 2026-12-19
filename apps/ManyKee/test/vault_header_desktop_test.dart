import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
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
  // Its own file: the app theme takes its button sizes from the platform
  // the first time it is built, so a desktop test cannot share an isolate
  // with the Android ones.
  // Measure text the way the web build draws it: the theme's families are
  // not on the web, so text falls through to the bundled Roboto.
  setUpAll(() async {
    final bytes = File('fonts/roboto/Roboto-Regular.ttf').readAsBytesSync();
    final loader = FontLoader('Avenir Next')
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> expectOneRow(WidgetTester tester) async {
    final header = find.byType(MAppHeader);
    double centre(Finder finder) =>
        tester.getCenter(find.descendant(of: header, matching: finder)).dy;
    final row = centre(find.byType(ManyKeeMark));
    for (final finder in <Finder>[
      find.text('ManyKee'),
      find.text('Unsaved'),
      find.text('Save'),
      _iconButton('Vault actions'),
      _iconButton('Use dark theme'),
      _iconButton('Lock'),
    ]) {
      expect(
        centre(finder),
        moreOrLessEquals(row, epsilon: 4),
        reason: '$finder',
      );
    }
  }

  testWidgets('the header keeps to one row at 390 px with unsaved changes', (
    tester,
  ) async {
    // A narrow desktop window: pointer-sized buttons.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await _openDirtyVault(tester, 390);
      expect(find.widgetWithText(MButton, 'Save'), findsOneWidget);
      await expectOneRow(tester);
      // The short badge reads whole rather than as "Unsav…".
      final badge = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.descendant(
            of: find.byType(MAppHeader),
            matching: find.text('Unsaved'),
          ),
          matching: find.byType(RichText),
        ),
      );
      expect(badge.didExceedMaxLines, isFalse);
      expect(
        badge.size.width,
        greaterThanOrEqualTo(badge.getMaxIntrinsicWidth(double.infinity)),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
