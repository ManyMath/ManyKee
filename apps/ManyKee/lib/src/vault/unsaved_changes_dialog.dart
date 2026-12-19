import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

enum UnsavedChangesAction { save, discard }

/// Asks how to proceed when locking or closing [name] would drop its
/// unsaved changes. [closing] says which of the two is happening.
Future<UnsavedChangesAction?> showUnsavedChangesDialog(
  BuildContext context, {
  String? name,
  bool closing = false,
}) {
  final title = name == null
      ? 'Save your changes?'
      : "Save changes to '$name'?";
  return showMDialog<UnsavedChangesAction>(
    context,
    semanticLabel: title,
    builder: (BuildContext ctx) {
      return MDialogContent(
        title: title,
        description:
            'Save them before ${closing ? 'closing' : 'locking'}, or '
            'discard them. Discarded changes can\'t be brought back.',
        actions: <Widget>[
          MButton(
            variant: MButtonVariant.ghost,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          // Save is the dialog's confirm button, so Discard stays quiet.
          MButton(
            variant: MButtonVariant.destructiveOutline,
            onPressed: () =>
                Navigator.of(ctx).pop(UnsavedChangesAction.discard),
            child: const Text('Discard'),
          ),
          MButton(
            onPressed: () => Navigator.of(ctx).pop(UnsavedChangesAction.save),
            child: const Text('Save'),
          ),
        ],
      );
    },
  );
}
