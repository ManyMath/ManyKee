import 'dart:async';
import 'dart:typed_data';

import 'package:keepass_web/keepass_web.dart';

import '../state/web_file_storage_provider.dart';

// `package:keepass`'s `Database` and `MergeResult` are reached through
// `dart:ffi`, so this file must not import `package:keepass/keepass.dart`:
// that would pull `dart:ffi` into the web build. `MergeResult`,
// `MergeService` and `MergeServiceResult` are repeated here with the same
// shape as in `merge_service_native.dart`, so the shared `merge_page.dart`
// type-checks against whichever adapter the platform resolves to. Keep the
// two in step.
class MergeResult {
  MergeResult({
    this.entriesAdded = 0,
    this.entriesUpdated = 0,
    this.entriesDeleted = 0,
    this.entriesRelocated = 0,
    this.groupsAdded = 0,
    this.groupsUpdated = 0,
    this.groupsDeleted = 0,
    this.groupsRelocated = 0,
    this.totalChanges = 0,
    this.conflictsCount = 0,
    this.warningsCount = 0,
    this.warnings = const <String>[],
  });

  final int entriesAdded;
  final int entriesUpdated;
  final int entriesDeleted;
  final int entriesRelocated;
  final int groupsAdded;
  final int groupsUpdated;
  final int groupsDeleted;
  final int groupsRelocated;
  final int totalChanges;
  final int conflictsCount;
  final int warningsCount;
  final List<String> warnings;

  /// Reads the JSON `merge_databases` returns, which has the same keys as
  /// the native `MergeResult.toJson`.
  factory MergeResult.fromJson(Map<String, dynamic> json) => MergeResult(
    entriesAdded: json['entries_added'] as int? ?? 0,
    entriesUpdated: json['entries_updated'] as int? ?? 0,
    entriesDeleted: json['entries_deleted'] as int? ?? 0,
    entriesRelocated: json['entries_relocated'] as int? ?? 0,
    groupsAdded: json['groups_added'] as int? ?? 0,
    groupsUpdated: json['groups_updated'] as int? ?? 0,
    groupsDeleted: json['groups_deleted'] as int? ?? 0,
    groupsRelocated: json['groups_relocated'] as int? ?? 0,
    totalChanges: json['total_changes'] as int? ?? 0,
    conflictsCount: json['conflicts_count'] as int? ?? 0,
    warningsCount: json['warnings_count'] as int? ?? 0,
    warnings: (json['warnings'] as List<dynamic>?)?.cast<String>() ?? [],
  );
}

MergeService createMergeService() => WebMergeService();

class MergeServiceResult {
  MergeServiceResult({required this.mergeResult, required this.outputPath});

  final MergeResult mergeResult;
  final String outputPath;
}

/// See `merge_service_native.dart` for what each member promises.
abstract class MergeService {
  bool get savesByDownload;
  Future<void> openA({
    required String filePath,
    required String password,
    Uint8List? bytes,
  });
  Future<void> openB({
    required String filePath,
    required String password,
    Uint8List? bytes,
  });
  bool get bothOpen;
  Future<MergeResult> preview();
  bool isSourcePath(String path);
  Future<MergeServiceResult> saveMergedCopy({
    required String outputPath,
    required String outputPassword,
  });
  void dispose();
}

/// Merges two vaults in the browser with the same Rust merge the native
/// app uses, through its own keepassxc-wasm worker. A and B are opened
/// from the bytes the user picked, each with its own password, and the
/// merged copy is downloaded under a new name. Nothing is written over
/// either source, which the browser could not do anyway.
class WebMergeService implements MergeService {
  WebMergeService({
    KeePassWebApi? api,
    Future<void> Function(Uint8List bytes, String name)? download,
  }) : _api = api ?? KeePassWebApi(),
       _download =
           download ??
           ((bytes, name) => WebFileStorageProvider().save(bytes, name: name));

  final KeePassWebApi _api;
  final Future<void> Function(Uint8List bytes, String name) _download;
  int? _handleA;
  int? _handleB;
  MergeResult? _cachedResult;
  bool _disposed = false;

  @override
  bool get savesByDownload => true;

  @override
  bool get bothOpen => _handleA != null && _handleB != null;

  Future<int> _open(Uint8List? bytes, String password, int? previous) async {
    if (bytes == null) {
      throw ArgumentError.notNull('bytes');
    }
    await _api.init();
    if (previous != null) await _api.closeDatabase(previous);
    return _api.openDatabase(bytes, password: password);
  }

  @override
  Future<void> openA({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    final previous = _handleA;
    _handleA = null;
    _cachedResult = null;
    _handleA = await _open(bytes, password, previous);
  }

  @override
  Future<void> openB({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    final previous = _handleB;
    _handleB = null;
    _cachedResult = null;
    _handleB = await _open(bytes, password, previous);
  }

  @override
  Future<MergeResult> preview() async {
    final a = _handleA;
    final b = _handleB;
    if (a == null || b == null) {
      throw StateError(
        'Both vaults must be opened successfully before merging.',
      );
    }
    return _cachedResult ??= MergeResult.fromJson(
      await _api.mergeDatabases(a, b),
    );
  }

  @override
  bool isSourcePath(String path) => false;

  @override
  Future<MergeServiceResult> saveMergedCopy({
    required String outputPath,
    required String outputPassword,
  }) async {
    final result = await preview();
    final a = _handleA!;
    // A new file, as on native: a KDBX 3.1 source is written as KDBX 4.
    await _api.upgradeToKdbx4(a);
    final bytes = await _api.saveDatabase(a, password: outputPassword);
    await _download(Uint8List.fromList(bytes), outputPath);
    return MergeServiceResult(mergeResult: result, outputPath: outputPath);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final handles = <int?>[_handleA, _handleB];
    _handleA = null;
    _handleB = null;
    _cachedResult = null;
    unawaited(() async {
      for (final handle in handles) {
        if (handle == null) continue;
        try {
          await _api.closeDatabase(handle);
        } catch (_) {}
      }
      await _api.dispose();
    }());
  }
}
