import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'bindings.g.dart';
import 'error.dart';
import 'ffi_helpers.dart';
import 'group.dart';
import 'merge_result.dart';
import 'native_library.dart';

/// A KeePass KDBX database.
///
/// Wraps a native Rust database handle. Resources are freed automatically
/// by the garbage collector, or explicitly by calling [close].
class Database implements Finalizable {
  static final _finalizer = NativeFinalizer(
    nativeLibrary
        .lookup<NativeFunction<Void Function(Pointer<Void>)>>(
            'kpxc_database_free')
        .cast(),
  );

  final Pointer<KpxcDatabase> _handle;
  bool _closed = false;

  Database._(this._handle) {
    _finalizer.attach(this, _handle.cast(), detach: this);
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Database is closed');
  }

  /// The raw native handle. For internal use by Entry/Group/merge operations.
  Pointer<KpxcDatabase> get handle {
    _ensureOpen();
    return _handle;
  }

  /// Create a new, empty KDBX4 database in memory, not yet saved to disk.
  /// Call [save]/[saveWithKeyFile] to write it out once the caller has
  /// picked a destination path and unlock credentials.
  factory Database.create() {
    final handle = bindings.kpxc_database_create();
    if (handle == nullptr) {
      throw KeePassError.fromLastError('Failed to create database');
    }
    return Database._(handle);
  }

  /// Open a KDBX database with a password.
  factory Database.open(String path, {required String password}) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    try {
      final handle = bindings.kpxc_database_open(pathPtr, passPtr);
      if (handle == nullptr) {
        throw KeePassError.fromLastError('Failed to open database');
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
    }
  }

  factory Database.openWithKeyFile(
    String path, {
    required String password,
    required String keyFilePath,
  }) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    try {
      final handle =
          bindings.kpxc_database_open_with_keyfile(pathPtr, passPtr, keyPtr);
      if (handle == nullptr) {
        throw KeePassError.fromLastError(
            'Failed to open database with key file');
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
    }
  }

  factory Database.openWithKeyFileAndYubiKey(
    String path, {
    required String password,
    required String keyFilePath,
    required String slot,
    int serial = 0,
  }) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    final slotPtr = toNativeString(slot);
    try {
      final handle = bindings.kpxc_database_open_with_keyfile_and_yubikey(
        pathPtr,
        passPtr,
        keyPtr,
        slotPtr,
        serial,
      );
      if (handle == nullptr) {
        throw KeePassError.fromLastError(
          'Failed to open database with key file and YubiKey',
        );
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
      freeNativeString(slotPtr);
    }
  }

  factory Database.openWithKeyFileAndLocalChallenge(
    String path, {
    required String password,
    required String keyFilePath,
    required String hexSecret,
  }) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    final secretPtr = toNativeString(hexSecret);
    try {
      final handle =
          bindings.kpxc_database_open_with_keyfile_and_local_challenge(
        pathPtr,
        passPtr,
        keyPtr,
        secretPtr,
      );
      if (handle == nullptr) {
        throw KeePassError.fromLastError(
          'Failed to open database with key file and local challenge',
        );
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
      freeNativeString(secretPtr);
    }
  }

  /// Save the database to a file.
  void save(String path, {required String password}) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    try {
      final result = bindings.kpxc_database_save(_handle, pathPtr, passPtr);
      KeePassError.checkResult(result, 'Failed to save database');
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
    }
  }

  /// Save the database using a password + key file composite key.
  void saveWithKeyFile(
    String path, {
    required String password,
    required String keyFilePath,
  }) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    try {
      final result = bindings.kpxc_database_save_with_keyfile(
        _handle,
        pathPtr,
        passPtr,
        keyPtr,
      );
      KeePassError.checkResult(result, 'Failed to save database with key file');
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
    }
  }

  void saveWithKeyFileAndLocalChallenge(
    String path, {
    required String password,
    required String keyFilePath,
    required String hexSecret,
  }) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    final secretPtr = toNativeString(hexSecret);
    try {
      final result =
          bindings.kpxc_database_save_with_keyfile_and_local_challenge(
        _handle,
        pathPtr,
        passPtr,
        keyPtr,
        secretPtr,
      );
      KeePassError.checkResult(
        result,
        'Failed to save database with key file and local challenge',
      );
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
      freeNativeString(secretPtr);
    }
  }

  void saveWithYubiKey(
    String path, {
    required String password,
    required String slot,
    int serial = 0,
  }) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final slotPtr = toNativeString(slot);
    try {
      final result = bindings.kpxc_database_save_with_yubikey(
        _handle,
        pathPtr,
        passPtr,
        slotPtr,
        serial,
      );
      KeePassError.checkResult(result, 'Failed to save database with YubiKey');
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(slotPtr);
    }
  }

  void saveWithKeyFileAndYubiKey(
    String path, {
    required String password,
    required String keyFilePath,
    required String slot,
    int serial = 0,
  }) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final keyPtr = toNativeString(keyFilePath);
    final slotPtr = toNativeString(slot);
    try {
      final result = bindings.kpxc_database_save_with_keyfile_and_yubikey(
        _handle,
        pathPtr,
        passPtr,
        keyPtr,
        slotPtr,
        serial,
      );
      KeePassError.checkResult(
        result,
        'Failed to save database with key file and YubiKey',
      );
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(keyPtr);
      freeNativeString(slotPtr);
    }
  }

  void saveWithLocalChallenge(
    String path, {
    required String password,
    required String hexSecret,
  }) {
    _ensureOpen();
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final secretPtr = toNativeString(hexSecret);
    try {
      final result = bindings.kpxc_database_save_with_local_challenge(
        _handle,
        pathPtr,
        passPtr,
        secretPtr,
      );
      KeePassError.checkResult(
        result,
        'Failed to save database with local challenge',
      );
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(secretPtr);
    }
  }

  /// Save the database to a temporary file and return its bytes.
  List<int> saveBytes({
    required String password,
    List<int>? keyFileBytes,
    String? yubiKeySlot,
    int yubiKeySerial = 0,
    String? localChallengeHex,
  }) {
    _ensureOpen();
    final tempDir = Directory.systemTemp.createTempSync('manykee_save_');
    final tempFile = File('${tempDir.path}/data.kdbx');

    File? tempKeyFile;
    try {
      if (keyFileBytes != null) {
        tempKeyFile = File('${tempDir.path}/data.key');
        tempKeyFile.writeAsBytesSync(keyFileBytes, flush: true);
      }

      if (localChallengeHex != null && tempKeyFile != null) {
        saveWithKeyFileAndLocalChallenge(
          tempFile.path,
          password: password,
          keyFilePath: tempKeyFile.path,
          hexSecret: localChallengeHex,
        );
      } else if (localChallengeHex != null) {
        saveWithLocalChallenge(
          tempFile.path,
          password: password,
          hexSecret: localChallengeHex,
        );
      } else if (yubiKeySlot != null && tempKeyFile != null) {
        saveWithKeyFileAndYubiKey(
          tempFile.path,
          password: password,
          keyFilePath: tempKeyFile.path,
          slot: yubiKeySlot,
          serial: yubiKeySerial,
        );
      } else if (yubiKeySlot != null) {
        saveWithYubiKey(
          tempFile.path,
          password: password,
          slot: yubiKeySlot,
          serial: yubiKeySerial,
        );
      } else if (tempKeyFile != null) {
        saveWithKeyFile(
          tempFile.path,
          password: password,
          keyFilePath: tempKeyFile.path,
        );
      } else {
        save(tempFile.path, password: password);
      }
      return tempFile.readAsBytesSync();
    } finally {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  }

  /// Get the root group of the database.
  Group get rootGroup {
    _ensureOpen();
    final uuidStr = readAndFreeStringOrThrow(
      bindings.kpxc_database_root_uuid(_handle),
      'Failed to get root group UUID',
    );
    return Group(this, uuidStr);
  }

  /// The Recycle Bin settings: `enabled` (deleting moves to the bin) and
  /// the bin group's `uuid`, null until the first delete creates it.
  Map<String, dynamic> recycleBin() {
    final jsonStr = readAndFreeStringOrThrow(
      bindings.kpxc_database_recycle_bin(handle),
      'Failed to read the Recycle Bin settings',
    );
    return Map<String, dynamic>.from(json.decode(jsonStr) as Map);
  }

  /// The KDBX version this database was read as and will be saved as, such
  /// as "3.1" or "4.0".
  String get kdbxVersion => readAndFreeStringOrThrow(
        bindings.kpxc_database_kdbx_version(handle),
        'Failed to read the KDBX version',
      );

  /// Whether [save] will refuse this database until [upgradeToKdbx4] is
  /// called. ManyKee writes KDBX 4 only, so a database read from a KDBX 3.1
  /// file has to be upgraded first. Ask the user before doing that.
  bool get needsKdbx4Upgrade => kdbxVersion.startsWith('3.');

  /// Switches a database read from a KDBX 3.1 file to KDBX 4, so the next
  /// [save] writes KDBX 4. A KDBX 4 database is left as it is.
  void upgradeToKdbx4() {
    KeePassError.checkResult(
      bindings.kpxc_database_upgrade_to_kdbx4(handle),
      'Failed to switch the database to KDBX 4',
    );
  }

  /// Permanently deletes everything in the Recycle Bin.
  void emptyRecycleBin() {
    KeePassError.checkResult(
      bindings.kpxc_database_empty_recycle_bin(handle),
      'Failed to empty the Recycle Bin',
    );
  }

  /// Merge another database into this one.
  /// Returns a [MergeResult] with counts and details.
  MergeResult merge(Database other) {
    _ensureOpen();
    other._ensureOpen();
    final jsonPtr = bindings.kpxc_database_merge(_handle, other._handle);
    if (jsonPtr == nullptr) {
      throw KeePassError.fromLastError('Merge failed');
    }
    final jsonStr = readAndFreeString(jsonPtr)!;
    return MergeResult.fromJson(json.decode(jsonStr) as Map<String, dynamic>);
  }

  factory Database.openWithYubiKey(
    String path, {
    required String password,
    required String slot,
    int serial = 0,
  }) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final slotPtr = toNativeString(slot);
    try {
      final handle = bindings.kpxc_database_open_with_yubikey(
        pathPtr,
        passPtr,
        slotPtr,
        serial,
      );
      if (handle == nullptr) {
        throw KeePassError.fromLastError('Failed to open with YubiKey');
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(slotPtr);
    }
  }

  factory Database.openWithLocalChallenge(
    String path, {
    required String password,
    required String hexSecret,
  }) {
    final pathPtr = toNativeString(path);
    final passPtr = toNativeString(password);
    final secretPtr = toNativeString(hexSecret);
    try {
      final handle = bindings.kpxc_database_open_with_local_challenge(
        pathPtr,
        passPtr,
        secretPtr,
      );
      if (handle == nullptr) {
        throw KeePassError.fromLastError(
          'Failed to open with local challenge',
        );
      }
      return Database._(handle);
    } finally {
      freeNativeString(pathPtr);
      freeNativeString(passPtr);
      freeNativeString(secretPtr);
    }
  }

  /// Enumerates connected YubiKeys. The native call clears the last error
  /// first and returns a JSON array (empty when none are attached), so a
  /// null result with an error message set means enumeration itself
  /// failed and is thrown rather than reported as "no keys".
  static List<Map<String, dynamic>> listYubiKeys() {
    final jsonPtr = bindings.kpxc_yubikey_list();
    if (jsonPtr == nullptr) {
      if (readLastNativeErrorMessage() != null) {
        throw KeePassError.fromLastError('Failed to enumerate YubiKeys');
      }
      return [];
    }
    final jsonStr = readAndFreeString(jsonPtr);
    if (jsonStr == null || jsonStr.isEmpty) return [];
    return (json.decode(jsonStr) as List).cast<Map<String, dynamic>>();
  }

  /// Explicitly close and free native resources.
  void close() {
    if (!_closed) {
      _finalizer.detach(this);
      bindings.kpxc_database_free(_handle);
      _closed = true;
    }
  }
}
