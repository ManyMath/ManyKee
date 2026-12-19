/// Keys for what `readEntryFields` reports beside an entry's fields.
///
/// The payload maps every field name to its value, so these keys start with
/// U+0001. KDBX keeps field names in XML, which cannot hold that character,
/// and the core refuses it in new names, so a custom field can have any
/// name, "expires" and "protected" included, without clashing with them.
///
/// keepass, keepass_web and keepass_ui each declare these keys, because none
/// of them depends on another. Keep the three copies the same.
abstract final class EntryPayloadKeys {
  /// Which fields are protected: `Map<String, bool>` keyed by field name.
  static const String protected = '\u0001protected';

  /// The entry's custom data, without its TOTP settings.
  static const String customData = '\u0001custom_data';

  /// The entry's tags, as a list of strings.
  static const String tags = '\u0001tags';

  /// When the entry expires (`YYYY-MM-DDTHH:MM:SSZ`, UTC), or null.
  static const String expires = '\u0001expires';

  /// Attachment names and sizes: `[{"name": String, "size": int}]`.
  static const String attachments = '\u0001attachments';

  /// Whether [name] is one of these keys rather than a field name.
  static bool isMetadata(String name) => name.startsWith('\u0001');
}
