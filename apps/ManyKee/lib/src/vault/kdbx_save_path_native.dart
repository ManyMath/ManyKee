import 'dart:io';

import '../merge/same_file.dart';

/// Why a vault must not be written to [path], or null when it may.
///
/// [selected] is what the save dialog returned and [path] is what ManyKee
/// will write ([selected] with `.kdbx` added). The dialog only asks before
/// replacing [selected], so a different existing [path] would be replaced
/// without asking. [openPaths] are vaults that are open, which a new file
/// must never replace.
String? kdbxSaveConflict({
  required String selected,
  required String path,
  Iterable<String> openPaths = const <String>[],
}) {
  final name = File(path).uri.pathSegments.last;
  if (openPaths.any((open) => pathsReferToSameFile(open, path))) {
    return '$name is a vault you have open. Choose a new file.';
  }
  if (path != selected && File(path).existsSync()) {
    return '$name already exists. Choose another name.';
  }
  return null;
}
