import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:manykee/src/app.dart';
import 'package:manykee/src/state/vault_state_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'unlock_page_test.dart' show FakeVaultState;

class _EngineVaultState extends FakeVaultState {
  _EngineVaultState(this.engine);

  final Future<void> Function() engine;

  @override
  Future<void> startEngine() => engine();
}

Widget _app(FakeVaultState state, {required VoidCallback onReload}) {
  return ProviderScope(
    overrides: <Override>[vaultStateProvider.overrideWith((ref) => state)],
    child: ManyKeeApp(
      engineTimeout: const Duration(seconds: 5),
      onReload: onReload,
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('an engine that fails to load gets one plain screen', (
    tester,
  ) async {
    var reloads = 0;
    await tester.pumpWidget(
      _app(
        _EngineVaultState(() async => throw StateError('no wasm')),
        onReload: () => reloads++,
      ),
    );
    await tester.pump();

    expect(find.text('ManyKee could not start'), findsOneWidget);
    expect(find.text('Your vault files are not affected.'), findsOneWidget);
    expect(find.textContaining('no wasm'), findsNothing);
    expect(find.textContaining('engine'), findsNothing);
    expect(find.text('Unlock'), findsNothing);
    await tester.tap(find.text('Reload'));
    expect(reloads, 1);
  });

  testWidgets('an engine that does not answer in time gets the same screen', (
    tester,
  ) async {
    final never = Completer<void>();
    await tester.pumpWidget(
      _app(_EngineVaultState(() => never.future), onReload: () {}),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('ManyKee could not start'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('ManyKee could not start'), findsOneWidget);
  });

  testWidgets('an engine that starts leaves the unlock page alone', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(_EngineVaultState(() async {}), onReload: () {}),
    );
    await tester.pump();

    expect(find.text('ManyKee could not start'), findsNothing);
    expect(find.text('Unlock'), findsWidgets);
  });
}
