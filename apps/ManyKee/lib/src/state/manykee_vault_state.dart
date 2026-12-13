import 'package:keepass_ui/keepass_ui.dart' show VaultState;

/// App-facing vault state contract for ManyKee.
///
/// Extends the UI-agnostic [VaultState] from `package:keepass_ui` with the
/// small surface the ManyKee pages need beyond browsing: the last-opened
/// file path (for the re-unlock view) and path-based unlocking.
///
/// Mutation methods throw here by default; platform states override the parts
/// they support with native FFI or web WASM-backed implementations.
abstract class ManyKeeVaultState extends VaultState {
  String? _errorDetail;

  /// Whether the app has a complete create-and-save workflow on this target.
  bool get supportsDatabaseCreation => false;

  /// Whether the app can safely merge another database on this target.
  bool get supportsDatabaseMerge => false;

  /// Raw error text behind the friendly [errorMessage], if any, for a muted
  /// detail line on the unlock page. Set via [setErrorWithDetail] on unlock
  /// failure; cleared with [clearError].
  String? get errorDetail => _errorDetail;

  /// Like [setError], additionally recording the raw [detail] behind the
  /// friendly [message].
  void setErrorWithDetail(String code, String message, {String? detail}) {
    _errorDetail = detail;
    setError(code, message);
  }

  @override
  void clearError() {
    _errorDetail = null;
    super.clearError();
  }

  /// Path of the most recently unlocked database, if any. Survives [lock] so
  /// the lock screen can offer a quick re-unlock.
  String? get lastFilePath;

  /// Whether unlocking [lastFilePath] again needs its key file chosen again.
  /// The web state forgets the key file's contents on lock; native states
  /// remember its path.
  bool get reunlockNeedsKeyFile => false;

  /// YubiKey slot remembered from the last successful unlock, if any. Lets
  /// the re-unlock view show the same touch-prompt hint as the full form.
  String? get lastYubiKeySlot => null;

  /// Opens and unlocks the database at [filePath].
  ///
  /// Does not throw on failure: errors are mapped to friendly messages via
  /// [VaultState.setError] and the vault stays locked.
  Future<void> unlockFromPath({
    required String filePath,
    required String password,
    String? keyFilePath,
    String? filename,
    String? yubiKeySlot,
  });

  /// Connected YubiKeys usable for challenge-response unlock, as raw
  /// descriptor maps from the keepass core. Empty on platforms without
  /// YubiKey support (web) or when none are plugged in.
  Future<List<Map<String, dynamic>>> listYubiKeys();

  /// Selects the database root so root-level entries can be browsed and
  /// created even when the database also contains groups.
  Future<void> selectRoot() =>
      throw UnimplementedError('root browsing is not supported');

  /// Creates a new database, saves it at [filePath], and opens it as the
  /// current vault.
  ///
  /// Password-only creation is the first app UI slice. Key-file/YubiKey
  /// creation can build on this once combined-credential creation is designed.
  Future<void> createDatabaseAtPath({
    required String filePath,
    required String password,
    String? filename,
  }) => throw UnimplementedError('Database creation is not implemented.');

  /// Forgets [lastFilePath] and any remembered key file so the unlock page
  /// returns to the full "choose a database" view.
  void openDifferentFile();

  @override
  Future<String> createEntry(String groupUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> updateEntry(
    String entryUuid,
    Map<String, String?> fields, {
    Set<String> protectedFields = const <String>{},
  }) => throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> deleteEntry(String entryUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> moveEntry(String entryUuid, String targetGroupUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<String> createGroup(String parentGroupUuid, String name) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> renameGroup(String groupUuid, String name) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> deleteGroup(String groupUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<void> moveGroup(String groupUuid, String targetParentUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  @override
  Future<List<int>> saveDatabase({
    required String password,
    List<int>? keyFileBytes,
  }) => throw UnimplementedError('Saving is not implemented.');

  /// Writes a copy of the current in-memory database to [filePath] without
  /// changing the currently-open database path or clearing dirty state.
  Future<void> saveCopyAs({
    required String filePath,
    required String password,
  }) => throw UnimplementedError('Saving a copy is not implemented.');
}
