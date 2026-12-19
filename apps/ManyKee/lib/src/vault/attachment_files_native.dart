import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Asks where to save [bytes] as [name] and writes them there. Returns
/// false if the user cancels.
Future<bool> saveAttachmentFile(Uint8List bytes, String name) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save attachment',
    fileName: name,
    bytes: bytes,
  );
  return path != null;
}
