import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

/// What the user is told before a KDBX 3.1 vault is first saved.
const String kdbx4UpgradeMessage =
    'Saving will update this vault to KDBX 4, which KeePassXC 2.4 and '
    'later open. Older KeePass apps may not.';

/// ManyKee writes KDBX 4 only. Before the first save of a vault read from a
/// KDBX 3.1 file, this says so and returns whether the user chose Save.
/// It returns true at once when [needsUpgrade] is false. Nothing is changed
/// here: the caller upgrades the vault just before it writes.
Future<bool> confirmKdbx4Upgrade(
  BuildContext context, {
  required bool needsUpgrade,
  String? name,
}) async {
  if (!needsUpgrade) return true;
  return showMConfirmDialog(
    context,
    title: name == null
        ? 'Update this vault to KDBX 4?'
        : "Update '$name' to KDBX 4?",
    message: kdbx4UpgradeMessage,
    confirmLabel: 'Save',
    maxWidth: 360,
  );
}
