/// Where a vault picked in a save dialog is written, and when ManyKee must
/// refuse to write it there.
library;

export 'kdbx_save_path_web.dart'
    if (dart.library.ffi) 'kdbx_save_path_native.dart'
    show kdbxSaveConflict;

/// [selected], from a save dialog, with `.kdbx` added when it is missing.
String kdbxSavePath(String selected) =>
    selected.toLowerCase().endsWith('.kdbx') ? selected : '$selected.kdbx';
