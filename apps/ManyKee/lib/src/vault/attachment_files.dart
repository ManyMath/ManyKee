/// Saving an attachment to the user's files: a browser download on the web,
/// a save dialog elsewhere.
library;

export 'attachment_files_web.dart'
    if (dart.library.ffi) 'attachment_files_native.dart'
    show saveAttachmentFile;
