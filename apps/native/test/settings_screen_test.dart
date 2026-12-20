import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:manykee_native/src/screens/settings_screen.dart';
import 'package:manykee_native/src/state/settings_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsScreen', () {
    late SettingsState settingsState;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settingsState = SettingsState();
      await settingsState.init();
    });

    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(settingsState: settingsState),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows clipboard controls and no switches that do nothing',
        (tester) async {
      await pumpScreen(tester);

      expect(find.text('Clipboard auto-clear'), findsOneWidget);
      expect(find.text('Clear clipboard on resume'), findsOneWidget);
      // There is no biometric or autofill provider, so no switches that
      // could never be turned on.
      expect(find.text('Biometric unlock'), findsNothing);
      expect(find.text('not supported on this platform'), findsNothing);
      expect(find.text('Autofill'), findsNothing);
      expect(find.text('coming soon'), findsNothing);

      await tester.tap(find.text('30 seconds').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('10 seconds').last);
      await tester.pumpAndSettle();

      await tester
          .tap(find.widgetWithText(SwitchListTile, 'Clear clipboard on resume'));
      await tester.pumpAndSettle();

      expect(settingsState.clipboardAutoClearSeconds, 10);
      expect(settingsState.clipboardPasteOnce, isTrue);
    });
  });
}
