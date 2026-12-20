import 'dart:io';
import 'dart:typed_data';

import 'package:keepass/keepass.dart';

import 'same_file.dart';

export 'package:keepass/keepass.dart' show MergeResult;

MergeService createMergeService() => _NativeMergeService();

/// Result of a full merge-and-save: the [MergeResult] counts plus the path
/// the merged database was written to.
class MergeServiceResult {
  MergeServiceResult({required this.mergeResult, required this.outputPath});

  final MergeResult mergeResult;
  final String outputPath;
}

/// Opens two KDBX databases independently, merges the second into the
/// first, and saves the result to a new file. The web adapter in
/// `merge_service_web.dart` keeps the same contract and must stay in step
/// with it.
///
/// Every step here is a direct (blocking) FFI call via `package:keepass`'s
/// `Database`, matching `packages/keepass_cli/lib/src/merge_command.dart`.
/// Safety is enforced by construction, not by convention: [openA] and
/// [openB] are the *only* way to obtain the opened-database handles this
/// class will merge, and each independently proves its database decrypts
/// before it is held onto. There is no code path that reaches [merge]
/// without both opens having already succeeded.
abstract class MergeService {
  /// Whether the merged copy is handed to the browser as a download named
  /// by `outputPath`, instead of written to a file the user picked. Then
  /// there are no file paths, [openA] and [openB] read `bytes`, and
  /// `filePath` is only the file's name.
  bool get savesByDownload;

  /// Opens source database A. Throws [KeePassError] if it fails to
  /// open/decrypt: callers must not treat A as mergeable unless this
  /// returns normally.
  Future<void> openA({
    required String filePath,
    required String password,
    Uint8List? bytes,
  });

  /// Opens source database B, independently of [openA]. Throws
  /// [KeePassError] if it fails to open/decrypt.
  Future<void> openB({
    required String filePath,
    required String password,
    Uint8List? bytes,
  });

  /// Whether both [openA] and [openB] have completed successfully. The
  /// merge preview/confirmation UI should not be reachable until this is
  /// true.
  bool get bothOpen;

  /// Merges B into A and returns the counts, without writing anything to
  /// disk yet. Requires [bothOpen].
  Future<MergeResult> preview();

  /// Whether [path] refers to source database A's or B's file on disk. The
  /// merged result must always go to a *new* file: writing it over either
  /// source would destroy the only copy of that side's data.
  bool isSourcePath(String path);

  /// Merges B into A (if not already merged via [preview]) and saves the
  /// result to a new file at [outputPath] using [outputPassword]. Requires
  /// [bothOpen]. Throws [ArgumentError] if [outputPath] is one of the
  /// source files (see [isSourcePath]).
  Future<MergeServiceResult> saveMergedCopy({
    required String outputPath,
    required String outputPassword,
  });

  /// Releases native resources. Safe to call multiple times and at any
  /// point (partial progress included).
  void dispose();
}

class _NativeMergeService implements MergeService {
  Database? _dbA;
  Database? _dbB;
  String? _pathA;
  String? _pathB;
  MergeResult? _cachedResult;

  @override
  bool get savesByDownload => false;

  @override
  bool get bothOpen => _dbA != null && _dbB != null;

  @override
  Future<void> openA({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    if (!File(filePath).existsSync()) {
      throw KeePassError.fromCode(
        'FILE_NOT_FOUND',
        'File not found: $filePath',
      );
    }
    _dbA?.close();
    _dbA = null;
    _pathA = null;
    _dbA = Database.open(filePath, password: password);
    _pathA = filePath;
  }

  @override
  Future<void> openB({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    if (!File(filePath).existsSync()) {
      throw KeePassError.fromCode(
        'FILE_NOT_FOUND',
        'File not found: $filePath',
      );
    }
    _dbB?.close();
    _dbB = null;
    _pathB = null;
    _dbB = Database.open(filePath, password: password);
    _pathB = filePath;
  }

  @override
  Future<MergeResult> preview() async => _merge();

  MergeResult _merge() {
    final a = _dbA;
    final b = _dbB;
    if (a == null || b == null) {
      throw StateError(
        'Both vaults must be opened successfully before merging.',
      );
    }
    return _cachedResult ??= a.merge(b);
  }

  @override
  bool isSourcePath(String path) {
    final a = _pathA;
    final b = _pathB;
    return (a != null && pathsReferToSameFile(path, a)) ||
        (b != null && pathsReferToSameFile(path, b));
  }

  @override
  Future<MergeServiceResult> saveMergedCopy({
    required String outputPath,
    required String outputPassword,
  }) async {
    final a = _dbA;
    if (a == null || _dbB == null) {
      throw StateError(
        'Both vaults must be opened successfully before merging.',
      );
    }
    if (isSourcePath(outputPath)) {
      throw ArgumentError.value(
        outputPath,
        'outputPath',
        'The merged copy must be saved to a new file, not over one of the '
            'source vaults.',
      );
    }
    final result = _merge();
    // The merged copy is a new file, so a KDBX 3.1 source is written out as
    // KDBX 4 without asking: neither source file is touched.
    a.upgradeToKdbx4();
    a.save(outputPath, password: outputPassword);
    return MergeServiceResult(mergeResult: result, outputPath: outputPath);
  }

  @override
  void dispose() {
    _dbA?.close();
    _dbB?.close();
    _dbA = null;
    _dbB = null;
    _pathA = null;
    _pathB = null;
    _cachedResult = null;
  }
}
