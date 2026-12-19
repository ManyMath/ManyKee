import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:manyui/manyui.dart';

import 'state/settings_state.dart';

final themeModeProvider = Provider<MThemeMode>((ref) {
  return ref.watch(manyKeeSettingsProvider).themeMode;
});

final MThemeData manyKeeLightTheme = MThemeData.workbenchLight(
  primary: const Color(0xFF2E7D32),
);

final MThemeData manyKeeDarkTheme = MThemeData.workbenchDark(
  primary: const Color(0xFF78C87C),
);

/// Whether the theme on screen is dark. A "system" preference resolves
/// against the platform brightness, the same way [MWidgetsApp] picks the
/// theme.
bool isDarkThemeActive(BuildContext context, MThemeMode mode) {
  switch (mode) {
    case MThemeMode.light:
      return false;
    case MThemeMode.dark:
      return true;
    case MThemeMode.system:
      return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  }
}
