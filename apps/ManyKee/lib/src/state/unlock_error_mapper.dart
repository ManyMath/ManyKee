/// A machine-readable error code plus a friendly message for the unlock UI.
///
/// [message] is always a single friendly sentence with no raw error text;
/// [detail] carries the (truncated) raw message for an optional muted
/// detail line under it.
typedef UnlockError = ({String code, String message, String? detail});

/// Truncates raw error text so a pathological message can't flood the UI.
String truncateErrorDetail(String rawMessage) =>
    rawMessage.length <= 300 ? rawMessage : '${rawMessage.substring(0, 300)}…';

/// Maps a raw `KeePassError` message onto a friendly unlock error.
///
/// Pure string matching, no keepass import, so it stays web-safe and unit
/// testable without the native library. Adapted from the reference Material
/// app (apps/native unlock_screen.dart).
///
/// The core cannot tell a wrong password from a wrong or missing key file,
/// so where a key file can be given ([keyFileAllowed]) the message names
/// both.
UnlockError mapUnlockError(
  String rawMessage, {
  String? filePath,
  bool keyFileAllowed = true,
}) {
  final message = rawMessage.toLowerCase();
  final detail = truncateErrorDetail(rawMessage);

  if (message.contains('failed to load native library') ||
      message.contains('native_worker') && message.contains('load')) {
    return (
      code: 'NATIVE_LIB_MISSING',
      message:
          'Could not start ManyKee. Your vault files are not affected. '
          'Restart ManyKee and try again.',
      detail: detail,
    );
  }
  if (message.contains('yubikey') || message.contains('challenge')) {
    if (message.contains('disconnect') || message.contains('removed')) {
      return (
        code: 'YUBIKEY_DISCONNECTED',
        message: 'Could not reach the YubiKey. Reconnect it and try again.',
        detail: detail,
      );
    }
    return (
      code: 'YUBIKEY_FAILED',
      message:
          'Could not read the YubiKey. Make sure it is plugged in, touch '
          'it if it blinks, and try again.',
      detail: detail,
    );
  }
  if (message.contains('password') ||
      (message.contains('key') && !message.contains('key file')) ||
      message.contains('credentials') ||
      message.contains('unpad') ||
      message.contains('padding')) {
    return (
      code: 'WRONG_PASSWORD',
      message: keyFileAllowed
          ? 'Could not unlock the vault. Check the password and key file.'
          : 'Could not unlock the vault. Check the password.',
      detail: detail,
    );
  }
  if (message.contains('no such file') ||
      message.contains('not found') ||
      message.contains('cannot open')) {
    return (
      code: 'FILE_NOT_FOUND',
      message: 'Could not find ${filePath ?? 'the selected file'}.',
      detail: detail,
    );
  }
  if (message.contains('permission') || message.contains('denied')) {
    return (
      code: 'PERMISSION_DENIED',
      message:
          'Could not open the file. Check that ManyKee is allowed to read '
          'it.',
      detail: detail,
    );
  }
  if (message.contains('locked') || message.contains('in use')) {
    return (
      code: 'FILE_LOCKED',
      message:
          'Could not open the file because another app is using it. Close '
          'that app and try again.',
      detail: detail,
    );
  }
  if (message.contains('kdbx identifier') ||
      message.contains('end of file') ||
      message.contains('database version')) {
    return (
      code: 'NOT_A_DATABASE',
      message:
          'Could not open the file. It is not a KeePass database, or it is '
          'damaged.',
      detail: detail,
    );
  }
  if (message.contains('header') || message.contains('corrupt')) {
    return (
      code: 'CORRUPT_HEADER',
      message: 'Could not open the file. Its header is damaged.',
      detail: detail,
    );
  }
  if (message.contains('kdbx') &&
      (message.contains('version') ||
          message.contains('format') ||
          message.contains('not a'))) {
    return (
      code: 'NOT_KDBX4',
      message: 'Could not open the file. ManyKee opens KDBX 4 files only.',
      detail: detail,
    );
  }
  return (
    code: 'PARSE_ERROR',
    message: 'Could not open the vault.',
    detail: detail,
  );
}
