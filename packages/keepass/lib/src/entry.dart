import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'database.dart';
import 'error.dart';
import 'ffi_helpers.dart';

/// An entry (credential) within a KeePass database.
///
/// Entries are accessed by UUID through the parent database.
class Entry {
  final Database _db;

  /// The UUID of this entry.
  final String uuid;

  Entry(this._db, this.uuid);

  String? getField(String fieldName) {
    final uuidPtr = toNativeString(uuid);
    final fieldPtr = toNativeString(fieldName);
    try {
      final valuePtr =
          bindings.kpxc_entry_get_field(_db.handle, uuidPtr, fieldPtr);
      return readAndFreeString(valuePtr);
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(fieldPtr);
    }
  }

  void setField(String fieldName, String value, {bool protected = false}) {
    final uuidPtr = toNativeString(uuid);
    final fieldPtr = toNativeString(fieldName);
    final valuePtr = toNativeString(value);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_set_field(
          _db.handle,
          uuidPtr,
          fieldPtr,
          valuePtr,
          protected ? 1 : 0,
        ),
        'Failed to set field $fieldName',
      );
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(fieldPtr);
      freeNativeString(valuePtr);
    }
  }

  String? get title => getField('Title');
  String? get userName => getField('UserName');
  String? get password => getField('Password');
  String? get url => getField('URL');
  String? get notes => getField('Notes');

  /// A safe list summary containing only UUID, Title, UserName, URL, and
  /// protection metadata. Protected summary values are blank.
  Map<String, dynamic> readInfo() {
    final uuidPtr = toNativeString(uuid);
    try {
      final jsonPtr = bindings.kpxc_entry_get_info(_db.handle, uuidPtr);
      final jsonStr = readAndFreeStringOrThrow(
        jsonPtr,
        'Failed to read entry summary',
      );
      return Map<String, dynamic>.from(
        json.decode(jsonStr) as Map<String, dynamic>,
      );
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  Map<String, dynamic> readFields() {
    final uuidPtr = toNativeString(uuid);
    try {
      final jsonPtr = bindings.kpxc_entry_read_fields(_db.handle, uuidPtr);
      final jsonStr = readAndFreeStringOrThrow(
        jsonPtr,
        'Failed to read entry fields',
      );
      return Map<String, dynamic>.from(
        json.decode(jsonStr) as Map<String, dynamic>,
      );
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  Map<String, dynamic>? getTotpCode() {
    final uuidPtr = toNativeString(uuid);
    try {
      final jsonPtr = bindings.kpxc_entry_get_totp(_db.handle, uuidPtr);
      final jsonStr = readAndFreeStringOrThrow(
        jsonPtr,
        'Failed to read TOTP payload',
      );
      final decoded = json.decode(jsonStr);
      if (decoded == null) {
        return null;
      }
      return Map<String, dynamic>.from(decoded as Map<String, dynamic>);
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  void move(String targetGroupUuid) {
    final uuidPtr = toNativeString(uuid);
    final targetPtr = toNativeString(targetGroupUuid);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_move(_db.handle, uuidPtr, targetPtr),
        'Failed to move entry',
      );
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(targetPtr);
    }
  }

  void delete({bool permanent = false}) {
    final uuidPtr = toNativeString(uuid);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_delete(_db.handle, uuidPtr, permanent ? 1 : 0),
        'Failed to delete entry',
      );
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  /// Moves this entry out of the Recycle Bin to the group it was deleted
  /// from, or the root group if that is gone.
  void restore() {
    final uuidPtr = toNativeString(uuid);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_restore(_db.handle, uuidPtr),
        'Failed to restore entry',
      );
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  /// Applies [changes] as one edit, recording one history item. Each change
  /// is a map with an `op` of `set_field`, `set_protected`, `remove_field`,
  /// `rename_field` or `set_expiry`; see `keepassxc::EntryChange`.
  void applyChanges(List<Map<String, Object?>> changes) {
    final uuidPtr = toNativeString(uuid);
    final changesPtr = toNativeString(json.encode(changes));
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_apply_changes(_db.handle, uuidPtr, changesPtr),
        'Failed to change entry',
      );
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(changesPtr);
    }
  }

  /// Previous versions, newest first: `index`, `modified`, `title`,
  /// `username` and the names of the fields the next version `changed`.
  List<Map<String, dynamic>> history() {
    final uuidPtr = toNativeString(uuid);
    try {
      final jsonStr = readAndFreeStringOrThrow(
        bindings.kpxc_entry_history(_db.handle, uuidPtr),
        'Failed to read entry history',
      );
      return (json.decode(jsonStr) as List<dynamic>)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  /// Makes this entry match its previous version [index] (newest first).
  void restoreVersion(int index) {
    final uuidPtr = toNativeString(uuid);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_restore_version(_db.handle, uuidPtr, index),
        'Failed to restore version',
      );
    } finally {
      freeNativeString(uuidPtr);
    }
  }

  /// The contents of the attachment [name], or null if there is none.
  Uint8List? readAttachment(String name) {
    final uuidPtr = toNativeString(uuid);
    final namePtr = toNativeString(name);
    final lenPtr = calloc<UintPtr>();
    try {
      final data = bindings.kpxc_entry_attachment_get(
        _db.handle,
        uuidPtr,
        namePtr,
        lenPtr,
      );
      if (data == nullptr) return null;
      final length = lenPtr.value;
      try {
        return Uint8List.fromList(data.asTypedList(length));
      } finally {
        bindings.kpxc_bytes_free(data, length);
      }
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(namePtr);
      calloc.free(lenPtr);
    }
  }

  /// Adds the attachment [name], or replaces one with that name.
  void setAttachment(String name, List<int> bytes) {
    final uuidPtr = toNativeString(uuid);
    final namePtr = toNativeString(name);
    final data = malloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      KeePassError.checkResult(
        bindings.kpxc_entry_attachment_set(
          _db.handle,
          uuidPtr,
          namePtr,
          data,
          bytes.length,
        ),
        'Failed to add attachment',
      );
    } finally {
      data.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      malloc.free(data);
      freeNativeString(uuidPtr);
      freeNativeString(namePtr);
    }
  }

  /// Removes the attachment [name].
  void removeAttachment(String name) {
    final uuidPtr = toNativeString(uuid);
    final namePtr = toNativeString(name);
    try {
      KeePassError.checkResult(
        bindings.kpxc_entry_attachment_remove(_db.handle, uuidPtr, namePtr),
        'Failed to remove attachment',
      );
    } finally {
      freeNativeString(uuidPtr);
      freeNativeString(namePtr);
    }
  }

  @override
  String toString() {
    try {
      return 'Entry($uuid, title: $title)';
    } catch (_) {
      return 'Entry($uuid)';
    }
  }
}
