import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:manyui/manyui.dart';

import '../state/entry_change.dart';

/// Lists an entry's previous versions, newest first. Returns the version
/// the user chose to restore, or null.
Future<EntryVersion?> showEntryHistoryDialog(
  BuildContext context, {
  required String entryName,
  required Future<List<EntryVersion>> Function() loadVersions,
}) {
  return showMDialog<EntryVersion>(
    context,
    builder: (_) =>
        _EntryHistoryContent(entryName: entryName, loadVersions: loadVersions),
  );
}

/// "8 Dec 2026, 10:21" in local time.
String formatVersionTime(DateTime? time) {
  if (time == null) return 'Unknown time';
  const months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = time.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} ${months[local.month - 1]} ${local.year}, '
      '$hour:$minute';
}

String _fieldLabel(String name) => switch (name) {
  'UserName' => 'Username',
  _ => name,
};

class _EntryHistoryContent extends HookWidget {
  const _EntryHistoryContent({
    required this.entryName,
    required this.loadVersions,
  });

  final String entryName;
  final Future<List<EntryVersion>> Function() loadVersions;

  @override
  Widget build(BuildContext context) {
    final attempt = useState(0);
    final future = useMemoized(loadVersions, <Object?>[attempt.value]);
    final snapshot = useFuture(future);
    final theme = MTheme.of(context);

    final Widget body;
    if (snapshot.hasError) {
      body = MAlert(
        variant: MAlertVariant.destructive,
        title: 'History could not be loaded',
        message: 'The entry is unchanged. Try again.',
        actions: <Widget>[
          MButton(
            variant: MButtonVariant.outline,
            onPressed: () => attempt.value++,
            child: const Text('Retry'),
          ),
        ],
      );
    } else if (!snapshot.hasData) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: MLoadingState(message: 'Loading history'),
      );
    } else if (snapshot.data!.isEmpty) {
      body = Text(
        'No earlier versions yet. Each change keeps the version before it.',
        style: theme.typography.body.copyWith(
          color: theme.colors.mutedForeground,
        ),
      );
    } else {
      final versions = snapshot.data!;
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var i = 0; i < versions.length; i++) ...<Widget>[
            if (i > 0) const MDivider(),
            _VersionRow(
              version: versions[i],
              onRestore: () => Navigator.of(context).pop(versions[i]),
            ),
          ],
        ],
      );
    }

    return MDialogContent(
      title: 'History',
      description: entryName,
      maxWidth: 460,
      content: body,
      actions: <Widget>[
        MButton(
          variant: MButtonVariant.ghost,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({required this.version, required this.onRestore});

  final EntryVersion version;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final muted = theme.typography.caption.copyWith(
      color: theme.colors.mutedForeground,
    );
    final when = formatVersionTime(version.modified);
    final summary = <String>[
      if (version.title.isNotEmpty) version.title,
      if (version.username.isNotEmpty) version.username,
    ].join(', ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(when, style: theme.typography.label),
                if (summary.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(summary, style: muted, overflow: TextOverflow.ellipsis),
                ],
                if (version.changed.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    'Changed after this: '
                    '${version.changed.map(_fieldLabel).join(', ')}',
                    style: muted,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          MButton(
            variant: MButtonVariant.outline,
            size: MButtonSize.sm,
            semanticLabel: 'Restore the version from $when',
            onPressed: onRestore,
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }
}
