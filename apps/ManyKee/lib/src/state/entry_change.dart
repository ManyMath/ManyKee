import 'package:keepass_ui/keepass_ui.dart' show EntryPayloadKeys;

export 'package:keepass_ui/keepass_ui.dart' show EntryPayloadKeys;

/// One change to an entry. A list of them is applied as a single edit, so the
/// entry's history gains one version per save.
class EntryChange {
  const EntryChange._(this._json);

  /// Sets a field's value, creating the field if needed.
  EntryChange.setField(String name, String value, {bool protected = false})
    : this._(<String, Object?>{
        'op': 'set_field',
        'name': name,
        'value': value,
        'protected': protected,
      });

  /// Changes whether a field is protected without changing its value.
  EntryChange.setProtected(String name, bool protected)
    : this._(<String, Object?>{
        'op': 'set_protected',
        'name': name,
        'protected': protected,
      });

  /// Removes a custom field.
  EntryChange.removeField(String name)
    : this._(<String, Object?>{'op': 'remove_field', 'name': name});

  /// Renames a custom field, keeping its value and protection.
  EntryChange.renameField(String from, String to)
    : this._(<String, Object?>{'op': 'rename_field', 'from': from, 'to': to});

  /// Sets when the entry expires, or clears it with null.
  EntryChange.setExpiry(DateTime? expires)
    : this._(<String, Object?>{
        'op': 'set_expiry',
        'expires': expires?.toUtc().toIso8601String(),
      });

  final Map<String, Object?> _json;

  Map<String, Object?> toJson() => Map<String, Object?>.of(_json);

  @override
  bool operator ==(Object other) =>
      other is EntryChange && _mapEquals(other._json, _json);

  @override
  int get hashCode => Object.hashAllUnordered(
    _json.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );

  @override
  String toString() => 'EntryChange($_json)';
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) =>
    a.length == b.length &&
    a.entries.every(
      (entry) => b.containsKey(entry.key) && b[entry.key] == entry.value,
    );

/// A previous version of an entry, as listed by `entryHistory`.
class EntryVersion {
  const EntryVersion({
    required this.index,
    required this.modified,
    required this.title,
    required this.username,
    required this.changed,
  });

  factory EntryVersion.fromMap(Map<String, dynamic> map) => EntryVersion(
    index: (map['index'] as num).toInt(),
    modified: _parseTime(map['modified']),
    title: map['title'] as String? ?? '',
    username: map['username'] as String? ?? '',
    changed: <String>[
      for (final name in (map['changed'] as List?) ?? const <dynamic>[])
        name.toString(),
    ],
  );

  /// Position in the history, newest first. Pass it to restore this version.
  final int index;

  /// When this version was saved, in local time.
  final DateTime? modified;
  final String title;
  final String username;

  /// Fields and attachments the next newer version changed.
  final List<String> changed;
}

/// An attachment's name and size in bytes.
class EntryAttachment {
  const EntryAttachment({required this.name, required this.size});

  final String name;
  final int size;

  /// Reads the attachment list from a `readEntryFields` payload.
  static List<EntryAttachment> listFrom(Map<String, dynamic> fields) {
    final raw = fields[EntryPayloadKeys.attachments];
    if (raw is! List) return const <EntryAttachment>[];
    return <EntryAttachment>[
      for (final item in raw)
        if (item is Map)
          EntryAttachment(
            name: item['name'].toString(),
            size: (item['size'] as num?)?.toInt() ?? 0,
          ),
    ];
  }
}

/// Reads the expiry time from a `readEntryFields` payload, in local time.
DateTime? entryExpiry(Map<String, dynamic> fields) =>
    _parseTime(fields[EntryPayloadKeys.expires]);

DateTime? _parseTime(Object? raw) =>
    raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
