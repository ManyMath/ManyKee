/// A browser downloads new files, so nothing on disk can be replaced.
String? kdbxSaveConflict({
  required String selected,
  required String path,
  Iterable<String> openPaths = const <String>[],
}) => null;
