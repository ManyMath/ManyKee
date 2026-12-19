import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:keepass_ui/keepass_ui.dart' show ClipboardManager;
import 'package:manyui/manyui.dart';
import 'package:manyui_riverpod/manyui_riverpod.dart';

import 'engine_failure.dart';
import 'reload_page.dart';
import 'state/recent_database.dart';
import 'state/manykee_vault_state.dart';
import 'state/security_scoped_file_access.dart';
import 'state/settings_state.dart';
import 'state/vault_state_provider.dart';
import 'state/vault_sessions.dart';
import 'services/screen_protection.dart';
import 'theme.dart';
import 'unlock/unlock_page.dart';
import 'vault/vault_page.dart';

class ManyKeeApp extends ConsumerStatefulWidget {
  const ManyKeeApp({
    this.engineTimeout = engineStartTimeout,
    this.onReload = reloadPage,
    super.key,
  });

  /// How long the KeePass engine has to start before the app gives up.
  final Duration engineTimeout;

  /// Reloads the page from the engine failure screen.
  final VoidCallback onReload;

  @override
  ConsumerState<ManyKeeApp> createState() => _ManyKeeAppState();
}

class _ManyKeeAppState extends ConsumerState<ManyKeeApp>
    with WidgetsBindingObserver {
  Timer? _idleTimer;
  ManyKeeSettings? _appliedSettings;
  bool? _appliedLockedState;
  bool? _appliedDirtyState;
  bool? _appliedScreenProtectionState;
  late final SecurityScopedFileAccess _securityScopedFileAccess;
  bool _engineFailed = false;

  @override
  void initState() {
    super.initState();
    _securityScopedFileAccess = ref.read(securityScopedFileAccessProvider);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_startEngine());
  }

  Future<void> _startEngine() async {
    try {
      await ref
          .read(vaultStateProvider)
          .startEngine()
          .timeout(widget.engineTimeout);
    } catch (_) {
      if (mounted) setState(() => _engineFailed = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idleTimer?.cancel();
    unawaited(ScreenProtection.setSecure(false));
    unawaited(_securityScopedFileAccess.releaseAll());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(ClipboardManager.handleAppLifecycleState(state));
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused) {
      return;
    }

    final settings = ref.read(manyKeeSettingsProvider);
    final vault = ref.read(vaultStateProvider);
    if (settings.lockOnBackground) {
      _lockCleanVaults(vault);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(manyKeeSettingsProvider);
    final mode = ref.watchMThemeMode(themeModeProvider);
    final vault = ref.watch(vaultStateProvider);
    ref.watch(manyKeeSettingsLoaderProvider);
    ref.watch(manyKeeSettingsPersistenceProvider);
    ref.watch(recentDatabasesLoaderProvider);
    ref.watch(recentDatabasesPersistenceProvider);
    _syncRuntimeEffects(settings, vault);

    return MWidgetsApp(
      title: 'ManyKee',
      theme: manyKeeLightTheme,
      darkTheme: manyKeeDarkTheme,
      themeMode: mode,
      debugShowCheckedModeBanner: false,
      // Installed above the Navigator so activity inside dialogs and pushed
      // pages (Settings, Merge) also resets the idle auto-lock timer.
      builder: (context, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _handleActivity(),
        onPointerMove: (_) => _handleActivity(),
        onPointerSignal: (_) => _handleActivity(),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            _handleActivity();
            return KeyEventResult.ignored;
          },
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: _engineFailed
          ? EngineFailureScreen(onReload: widget.onReload)
          : vault.isLocked
          ? const UnlockPage()
          : const VaultPage(),
    );
  }

  void _syncRuntimeEffects(ManyKeeSettings settings, ManyKeeVaultState vault) {
    ClipboardManager.configure(
      clearDelay: settings.clipboardAutoClearDelay,
      pasteOnceEnabled: settings.clipboardPasteOnce,
    );
    final secure = settings.screenProtectionEnabled && _hasUnlockedVault(vault);
    if (_appliedScreenProtectionState != secure) {
      _appliedScreenProtectionState = secure;
      unawaited(ScreenProtection.setSecure(secure));
    }

    if (_appliedSettings == settings &&
        _appliedLockedState == vault.isLocked &&
        _appliedDirtyState == vault.isDirty) {
      return;
    }
    _appliedSettings = settings;
    _appliedLockedState = vault.isLocked;
    _appliedDirtyState = vault.isDirty;
    _restartIdleTimer(settings, vault);
  }

  void _handleActivity() {
    final settings = ref.read(manyKeeSettingsProvider);
    final vault = ref.read(vaultStateProvider);
    _restartIdleTimer(settings, vault);
  }

  void _restartIdleTimer(ManyKeeSettings settings, ManyKeeVaultState vault) {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!_hasAutoLockCandidate(vault) ||
        settings.autoLockTimeout == Duration.zero) {
      return;
    }

    _idleTimer = Timer(settings.autoLockTimeout, () {
      if (!mounted) return;
      final vault = ref.read(vaultStateProvider);
      _lockCleanVaults(vault);
    });
  }

  bool _canAutoLock(ManyKeeVaultState vault) {
    return !vault.isLocked && !vault.isDirty;
  }

  bool _hasUnlockedVault(ManyKeeVaultState vault) {
    if (vault is VaultSessionsController) {
      return vault.hasUnlockedSessions;
    }
    return !vault.isLocked;
  }

  bool _hasAutoLockCandidate(ManyKeeVaultState vault) {
    if (vault is VaultSessionsController) {
      return vault.hasUnlockedCleanSessions;
    }
    return _canAutoLock(vault);
  }

  void _lockCleanVaults(ManyKeeVaultState vault) {
    if (vault is VaultSessionsController) {
      if (vault.hasUnlockedCleanSessions) {
        unawaited(vault.lockCleanSessions());
      }
      return;
    }
    if (_canAutoLock(vault)) unawaited(vault.lock());
  }
}
