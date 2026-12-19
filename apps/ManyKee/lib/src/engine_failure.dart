import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

import 'branding.dart';

/// How long the web engine has to answer before ManyKee says it could not
/// start.
const Duration engineStartTimeout = Duration(seconds: 30);

/// What ManyKee shows instead of itself when the KeePass engine failed to
/// load or did not answer in time.
class EngineFailureScreen extends StatelessWidget {
  const EngineFailureScreen({required this.onReload, super.key});

  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final muted = theme.typography.body.copyWith(
      color: theme.colors.mutedForeground,
    );
    return ColoredBox(
      color: theme.colors.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const ExcludeSemantics(child: ManyKeeMark()),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      'ManyKee could not start',
                      style: theme.typography.headlineSmall,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Check your connection and reload the page. If it keeps '
                    'happening, try another browser.',
                    style: muted,
                  ),
                  const SizedBox(height: 8),
                  // ManyKee keeps vaults in the files you open, so a failed
                  // start cannot have touched them.
                  Text('Your vault files are not affected.', style: muted),
                  const SizedBox(height: 20),
                  MButton(
                    autofocus: true,
                    onPressed: onReload,
                    child: const Text('Reload'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
