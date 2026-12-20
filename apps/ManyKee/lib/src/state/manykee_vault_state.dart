import 'package:flutter/foundation.dart';
import 'package:keepass_ui/keepass_ui.dart' show VaultState;

import 'entry_change.dart';

export 'entry_change.dart';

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

  /// Starts the KeePass engine ahead of the first unlock, so a build that
  /// cannot load it says so at once. Completes when the engine answers.
  /// Native builds load it on first use and need nothing here.
  Future<void> startEngine() async {}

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

  /// Files of every vault open in this window, locked or not. A save must
  /// never replace one of them with a new file.
  List<String> get openFilePaths => <String>[?lastFilePath];

  /// The open vault's file as it was picked or last saved, where the
  /// platform has no file paths (the browser). Null on native, where
  /// [lastFilePath] is read from disk instead.
  Uint8List? get lastFileBytes => null;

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
  }) => throw UnimplementedError('Vault creation is not implemented.');

  /// Forgets [lastFilePath] and any remembered key file so the unlock page
  /// returns to the full "choose a vault" view.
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

  String? _recycleBinUuid;
  bool _recycleBinEnabled = false;

  /// The Recycle Bin group, once the first delete has created it.
  String? get recycleBinUuid => _recycleBinUuid;

  /// Whether deleting moves items to the Recycle Bin. When false, deleting
  /// removes them for good.
  bool get recycleBinEnabled => _recycleBinEnabled;

  /// Reads the Recycle Bin settings from the open database:
  /// `{"enabled": bool, "uuid": String?}`.
  @protected
  Future<Map<String, dynamic>> fetchRecycleBin() async => const {};

  /// Also refreshes [recycleBinUuid], since the first delete creates the bin.
  @override
  Future<void> loadRootGroupsUsing(
    Future<List<Map<String, dynamic>>> Function(int handle, String groupUuid)
    listGroups,
  ) async {
    await super.loadRootGroupsUsing(listGroups);
    final info = await fetchRecycleBin();
    _recycleBinEnabled = info['enabled'] == true;
    _recycleBinUuid = info['uuid'] as String?;
  }

  @override
  void resetBrowsingState() {
    _recycleBinUuid = null;
    _recycleBinEnabled = false;
    super.resetBrowsingState();
  }

  /// Applies [changes] to an entry as one edit.
  Future<void> changeEntry(String entryUuid, List<EntryChange> changes) =>
      throw UnimplementedError('Editing is not implemented.');

  /// Deletes an entry for good, skipping the Recycle Bin.
  Future<void> deleteEntryPermanently(String entryUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  /// Deletes a group and everything in it for good.
  Future<void> deleteGroupPermanently(String groupUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  /// Moves an entry out of the Recycle Bin to the group it was deleted from.
  Future<void> restoreEntry(String entryUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  /// Moves a group out of the Recycle Bin to the group it was deleted from.
  Future<void> restoreGroup(String groupUuid) =>
      throw UnimplementedError('Editing is not implemented.');

  /// How many entries sit directly in a group.
  Future<int> countEntries(String groupUuid) =>
      throw UnimplementedError('Browsing is not implemented.');

  /// Deletes everything in the Recycle Bin for good.
  Future<void> emptyRecycleBin() =>
      throw UnimplementedError('Editing is not implemented.');

  /// An entry's previous versions, newest first.
  Future<List<EntryVersion>> entryHistory(String entryUuid) =>
      throw UnimplementedError('History is not implemented.');

  /// Makes an entry match one of its previous versions.
  Future<void> restoreEntryVersion(String entryUuid, int index) =>
      throw UnimplementedError('History is not implemented.');

  /// An attachment's contents, or null if there is none by that name.
  Future<Uint8List?> readAttachment(String entryUuid, String name) =>
      throw UnimplementedError('Attachments are not implemented.');

  /// Adds an attachment, replacing one with the same name.
  Future<void> setAttachment(String entryUuid, String name, List<int> bytes) =>
      throw UnimplementedError('Attachments are not implemented.');

  /// Removes an attachment.
  Future<void> removeAttachment(String entryUuid, String name) =>
      throw UnimplementedError('Attachments are not implemented.');

  /// Whether the open vault was read from a KDBX 3.1 file. ManyKee writes
  /// KDBX 4 only, so every save refuses such a vault until
  /// [upgradeToKdbx4] is called. The app asks the user before calling it.
  bool get needsKdbx4Upgrade => false;

  /// Switches the open vault to KDBX 4 in memory, so the next save writes
  /// KDBX 4. The file on disk changes only when the vault is saved.
  Future<void> upgradeToKdbx4() async {}

  /// Writes a copy of the current in-memory database to [filePath] without
  /// changing the currently-open database path or clearing dirty state.
  Future<void> saveCopyAs({
    required String filePath,
    required String password,
  }) => throw UnimplementedError('Saving a copy is not implemented.');
}
