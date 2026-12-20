import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:manyui/manyui.dart';
import 'package:manyui_hooks/manyui_hooks.dart';

import '../state/unlock_error_mapper.dart';
import '../vault/kdbx_save_path.dart';
import 'merge_service.dart';

/// Pushes [MergeDatabasesPage] onto the navigator.
///
/// Gated to an already-open vault: only reachable from `vault_page.dart`,
/// never from the unlock page. [currentFilePath] is the currently-open
/// vault's file, the merge always uses it as database A (re-proved via
/// its own independent password entry, not silently trusted), and only
/// prompts the user to pick database B (a divergent copy of the same
/// database, e.g. synced from another device, see `preview()`'s
/// doc comment on what the Rust merge engine supports). In the browser,
/// where there are no file paths, [currentFileBytes] are the open vault's
/// file as it was picked or last saved.
Future<void> showMergeDatabasesPage(
  BuildContext context, {
  required String currentFilePath,
  Uint8List? currentFileBytes,
}) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      pageBuilder: (context, _, __) => MergeDatabasesPage(
        currentFilePath: currentFilePath,
        currentFileBytes: currentFileBytes,
      ),
    ),
  );
}

/// The name a merged copy is downloaded under in the browser.
const String mergedDownloadName = 'merged.kdbx';

enum _MergeStep { openA, openB, confirm, done }

/// Safe merge-databases flow.
///
/// Required safety shape (see ROADMAP.md's ManyKee "Merge-databases UI"
/// item, do not simplify away any of these steps):
///  1. Open source database A (the currently-open vault's own file) through
///     a full independent unlock and reject the whole operation if it fails
///     to open/decrypt: never trust the already-open vault's in-memory
///     state as proof the file on disk still opens.
///  2. Do the same for source database B, independently.
///  3. Only once both are confirmed openable, show a merge preview (counts
///     from the `MergeResult` the Rust layer returns) and require explicit
///     confirmation.
///  4. Only then merge and write the result, to a *new* file the user
///     picks, or in the browser to a new download, so neither source is
///     ever overwritten.
class MergeDatabasesPage extends HookConsumerWidget {
  const MergeDatabasesPage({
    super.key,
    required this.currentFilePath,
    this.currentFileBytes,
    this.createService = createMergeService,
  });

  final String currentFilePath;

  /// The open vault's file contents, used where [MergeService.savesByDownload]
  /// says there are no paths to read from.
  final Uint8List? currentFileBytes;

  /// Builds the [MergeService] this page drives; defaults to the platform
  /// adapter. Overridable so widget tests can substitute a fake.
  final MergeService Function() createService;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = useMemoized(createService);
    useEffect(() => service.dispose, <Object?>[service]);

    final step = useState(_MergeStep.openA);
    final mergeResult = useState<MergeServiceResult?>(null);

    return MScaffold(
      header: MAppHeader(
        title: 'Merge vaults',
        leading: MIconButton(
          icon: MIconData.chevronLeft,
          label: 'Back',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: MCard(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: switch (step.value) {
                  // Keyed so step B starts with fresh hook state instead
                  // of inheriting A's pre-filled path and password.
                  _MergeStep.openA => _OpenSourceStep(
                    key: const ValueKey<String>('openA'),
                    label: 'A (this vault)',
                    description:
                        'The vault you have open, at $currentFilePath. '
                        'Enter its password again to continue.',
                    fixedFilePath: currentFilePath,
                    fixedBytes: currentFileBytes,
                    onOpened: (filePath, password, bytes) async {
                      await service.openA(
                        filePath: filePath,
                        password: password,
                        bytes: bytes,
                      );
                      step.value = _MergeStep.openB;
                    },
                  ),
                  _MergeStep.openB => _OpenSourceStep(
                    key: const ValueKey<String>('openB'),
                    label: 'B',
                    description:
                        'Choose the other copy of this vault, for '
                        'example one synced from another device. Only '
                        'copies of the same original vault can be '
                        'merged.',
                    onOpened: (filePath, password, bytes) async {
                      await service.openB(
                        filePath: filePath,
                        password: password,
                        bytes: bytes,
                      );
                      step.value = _MergeStep.confirm;
                    },
                  ),
                  _MergeStep.confirm => _ConfirmStep(
                    service: service,
                    onCancel: () => Navigator.of(context).maybePop(),
                    onMerged: (result) {
                      mergeResult.value = result;
                      step.value = _MergeStep.done;
                    },
                  ),
                  _MergeStep.done => _DoneStep(
                    result: mergeResult.value!,
                    downloaded: service.savesByDownload,
                  ),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _friendlyMessage(Object error, String filePath) {
  final mapped = mapUnlockError(
    error.toString(),
    filePath: filePath,
    keyFileAllowed: false,
  );
  return mapped.message;
}

const String _sourceOverwriteMessage =
    'Choose a new file for the merged copy. It cannot overwrite vault A '
    '(the open one) or vault B.';

/// Step 1 or 2: pick a file, optionally a key file, enter the password, and
/// attempt to open it. Only calls [onOpened], which advances the wizard,
/// after the service call inside it has succeeded; a thrown error stays on
/// this step with a friendly message.
class _OpenSourceStep extends HookWidget {
  const _OpenSourceStep({
    super.key,
    required this.label,
    required this.description,
    required this.onOpened,
    this.fixedFilePath,
    this.fixedBytes,
  });

  final String label;
  final String description;

  /// Gets the file's path (in the browser, its name) and, where the
  /// platform has them instead of a path, its bytes.
  final Future<void> Function(
    String filePath,
    String password,
    Uint8List? bytes,
  )
  onOpened;

  /// When set, this step uses this exact file (no picker shown), used for
  /// database A, which is always the currently-open vault's own file.
  final String? fixedFilePath;

  /// The contents of [fixedFilePath], in the browser.
  final Uint8List? fixedBytes;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final filePath = useState<String?>(fixedFilePath);
    final filename = useState<String?>(fixedFilePath);
    final fileBytes = useState<Uint8List?>(fixedBytes);
    final password = useState('');
    final passwordController = useMController<String>('');
    final opening = useState(false);
    final error = useState<String?>(null);
    final databaseFocus = useFocusNode();
    final passwordFocus = useFocusNode();

    final canOpen =
        filePath.value != null && password.value.isNotEmpty && !opening.value;

    Future<void> pickDatabase() async {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['kdbx'],
        dialogTitle: 'Choose vault $label',
        // The browser gives no paths, only the file's contents.
        withData: kIsWeb,
      );
      if (result != null && result.files.isNotEmpty) {
        final file = result.files.single;
        filePath.value = kIsWeb ? file.name : file.path;
        filename.value = file.name;
        fileBytes.value = file.bytes;
      }
    }

    Future<void> open() async {
      if (!canOpen) return;
      opening.value = true;
      error.value = null;
      try {
        await onOpened(
          filePath.value!,
          passwordController.value,
          fileBytes.value,
        );
      } catch (e) {
        error.value = _friendlyMessage(e, filePath.value!);
      }
      opening.value = false;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Open vault $label', style: theme.typography.headlineSmall),
        const SizedBox(height: 8),
        Text(
          description,
          style: theme.typography.bodySmall.copyWith(
            color: theme.colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 24),
        MField(
          label: 'Vault $label',
          focusNode: fixedFilePath == null ? databaseFocus : null,
          enabled: !opening.value,
          child: fixedFilePath != null
              ? Text(fixedFilePath!, overflow: TextOverflow.ellipsis)
              : MButton(
                  focusNode: databaseFocus,
                  variant: MButtonVariant.outline,
                  onPressed: opening.value ? null : pickDatabase,
                  child: Text(
                    filename.value ?? 'Choose file…',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
        ),
        const SizedBox(height: 16),
        MField(
          label: 'Master password',
          focusNode: passwordFocus,
          enabled: !opening.value,
          child: MTextField(
            focusNode: passwordFocus,
            controller: passwordController,
            obscureText: true,
            semanticLabel: 'Master password for vault $label',
            enabled: !opening.value,
            onChanged: (value) => password.value = value,
            onSubmitted: (_) => open(),
          ),
        ),
        if (error.value != null && !opening.value) ...[
          const SizedBox(height: 12),
          MAlert(variant: MAlertVariant.destructive, message: error.value!),
        ],
        if (opening.value) ...[
          const SizedBox(height: 16),
          const MProgress.indeterminate(semanticLabel: 'Opening'),
        ],
        const SizedBox(height: 24),
        MButton(
          onPressed: canOpen ? open : null,
          child: Text(opening.value ? 'Opening…' : 'Open vault $label'),
        ),
      ],
    );
  }
}

/// Step 3: both source databases are confirmed openable. Shows the
/// `MergeResult` preview (computed but not yet written to disk) and
/// requires the user to pick a destination file before merging for real.
class _ConfirmStep extends HookWidget {
  const _ConfirmStep({
    required this.service,
    required this.onCancel,
    required this.onMerged,
  });

  final MergeService service;
  final VoidCallback onCancel;
  final void Function(MergeServiceResult result) onMerged;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final previewFuture = useMemoized(service.preview);
    final previewSnapshot = useFuture(previewFuture);
    final preview = previewSnapshot.data;
    final previewFailed = previewSnapshot.hasError;
    final downloads = service.savesByDownload;

    final outputPath = useState<String?>(downloads ? mergedDownloadName : null);
    final outputPassword = useState('');
    final outputPasswordController = useMController<String>('');
    final saving = useState(false);
    final error = useState<String?>(null);
    final outputPathFocus = useFocusNode();
    final outputPasswordFocus = useFocusNode();

    final canSave =
        preview != null &&
        outputPath.value != null &&
        outputPassword.value.isNotEmpty &&
        !saving.value;

    Future<void> pickOutputPath() async {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save merged vault as…',
        fileName: 'merged.kdbx',
        type: FileType.custom,
        allowedExtensions: const <String>['kdbx'],
      );
      if (path == null) return;
      final candidate = kdbxSavePath(path);
      if (service.isSourcePath(candidate)) {
        outputPath.value = null;
        error.value = _sourceOverwriteMessage;
        return;
      }
      final conflict = kdbxSaveConflict(selected: path, path: candidate);
      if (conflict != null) {
        outputPath.value = null;
        error.value = 'Could not use that file. $conflict';
        return;
      }
      error.value = null;
      outputPath.value = candidate;
    }

    Future<void> confirmAndSave() async {
      if (!canSave) return;
      saving.value = true;
      error.value = null;
      try {
        final result = await service.saveMergedCopy(
          outputPath: outputPath.value!,
          outputPassword: outputPasswordController.value,
        );
        onMerged(result);
      } on ArgumentError {
        // The destination was (or became, via symlink/rename) one of the
        // source files; `isSourcePath` is also checked at pick time.
        outputPath.value = null;
        error.value = _sourceOverwriteMessage;
      } catch (_) {
        error.value = 'Could not save the merged copy.';
      }
      if (context.mounted) saving.value = false;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Review merge', style: theme.typography.headlineSmall),
        const SizedBox(height: 8),
        Text(
          'Nothing has been saved yet.',
          style: theme.typography.bodySmall.copyWith(
            color: theme.colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 20),
        if (preview != null)
          _MergePreviewCard(preview: preview)
        else if (previewFailed)
          const MAlert(
            variant: MAlertVariant.destructive,
            message: 'Could not compare the vaults.',
          )
        else
          const MProgress.indeterminate(semanticLabel: 'Comparing'),
        const SizedBox(height: 20),
        if (downloads)
          Text(
            'The merged copy downloads as $mergedDownloadName.',
            style: theme.typography.bodySmall,
          )
        else
          MField(
            label: 'Save merged copy as',
            focusNode: outputPathFocus,
            enabled: !saving.value,
            child: MButton(
              focusNode: outputPathFocus,
              variant: MButtonVariant.outline,
              onPressed: saving.value ? null : pickOutputPath,
              child: Text(
                outputPath.value ?? 'Choose destination…',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        const SizedBox(height: 16),
        MField(
          label: 'Master password for merged copy',
          focusNode: outputPasswordFocus,
          enabled: !saving.value,
          child: MTextField(
            focusNode: outputPasswordFocus,
            controller: outputPasswordController,
            obscureText: true,
            semanticLabel: 'Master password for the merged copy',
            enabled: !saving.value,
            onChanged: (value) => outputPassword.value = value,
            onSubmitted: (_) => confirmAndSave(),
          ),
        ),
        if (error.value != null && !saving.value) ...[
          const SizedBox(height: 12),
          MAlert(variant: MAlertVariant.destructive, message: error.value!),
        ],
        if (saving.value) ...[
          const SizedBox(height: 16),
          const MProgress.indeterminate(semanticLabel: 'Merging'),
        ],
        const SizedBox(height: 24),
        Row(
          children: <Widget>[
            Expanded(
              child: MButton(
                variant: MButtonVariant.outline,
                onPressed: saving.value ? null : onCancel,
                child: const Text('Cancel'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MButton(
                onPressed: canSave ? confirmAndSave : null,
                child: Text(
                  saving.value
                      ? 'Merging…'
                      : downloads
                      ? 'Download merged copy'
                      : 'Save merged copy',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MergePreviewCard extends StatelessWidget {
  const _MergePreviewCard({required this.preview});

  final MergeResult preview;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final rows = <MapEntry<String, int>>[
      MapEntry('Entries added', preview.entriesAdded),
      MapEntry('Entries updated', preview.entriesUpdated),
      MapEntry('Entries deleted', preview.entriesDeleted),
      MapEntry('Entries relocated', preview.entriesRelocated),
      MapEntry('Groups added', preview.groupsAdded),
      MapEntry('Groups updated', preview.groupsUpdated),
      MapEntry('Groups deleted', preview.groupsDeleted),
      MapEntry('Groups relocated', preview.groupsRelocated),
    ].where((e) => e.value > 0).toList();

    return MInsetPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Total changes: ${preview.totalChanges}',
            style: theme.typography.bodySmall.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (rows.isEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'No differences found.',
              style: theme.typography.bodySmall.copyWith(
                color: theme.colors.mutedForeground,
              ),
            ),
          ],
          for (final row in rows) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(row.key, style: theme.typography.bodySmall),
                Text('${row.value}', style: theme.typography.bodySmall),
              ],
            ),
          ],
          if (preview.conflictsCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              preview.conflictsCount == 1
                  ? '1 conflict resolved.'
                  : '${preview.conflictsCount} conflicts resolved.',
              style: theme.typography.bodySmall.copyWith(
                color: theme.colors.destructive,
              ),
            ),
          ],
          if (preview.warningsCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              preview.warningsCount == 1
                  ? '1 warning:'
                  : '${preview.warningsCount} warnings:',
              style: theme.typography.bodySmall.copyWith(
                color: theme.colors.destructive,
              ),
            ),
            for (final warning in preview.warnings)
              Text(
                '• $warning',
                style: theme.typography.caption.copyWith(
                  color: theme.colors.mutedForeground,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _DoneStep extends StatelessWidget {
  const _DoneStep({required this.result, required this.downloaded});

  final MergeServiceResult result;
  final bool downloaded;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Merge complete', style: theme.typography.headlineSmall),
        const SizedBox(height: 8),
        Text(
          downloaded
              ? 'The merged vault was downloaded as:'
              : 'The merged vault was saved to:',
          style: theme.typography.bodySmall.copyWith(
            color: theme.colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 4),
        Text(result.outputPath, style: theme.typography.bodySmall),
        const SizedBox(height: 20),
        _MergePreviewCard(preview: result.mergeResult),
        const SizedBox(height: 24),
        MButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
