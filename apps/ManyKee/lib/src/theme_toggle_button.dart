import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:manyui/manyui.dart';
import 'package:manyui_riverpod/manyui_riverpod.dart';

import 'state/settings_state.dart';
import 'theme.dart';

/// Switches between light and dark, starting from the theme on screen. The
/// icon and label name the theme it switches to, and the choice is saved.
class ThemeToggleButton extends ConsumerWidget {
  const ThemeToggleButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = isDarkThemeActive(
      context,
      ref.watchMThemeMode(themeModeProvider),
    );
    return MIconButton(
      icon: isDark ? MIconData.sun : MIconData.moon,
      label: isDark ? 'Use light theme' : 'Use dark theme',
      onPressed: () => ref
          .read(manyKeeSettingsControllerProvider)
          .toggleLightDarkTheme(isDark: isDark),
    );
  }
}
