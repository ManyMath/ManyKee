import 'entry_payload_keys.dart';

/// Flattens the shared Rust entry payload into the app-facing API shape.
Map<String, dynamic> normalizeEntryFieldsPayload(
  Map<String, dynamic> payload,
) {
  final fields = (payload['fields'] as Map?)?.cast<String, dynamic>();
  if (fields == null) {
    return payload;
  }

  return <String, dynamic>{
    for (final MapEntry(:key, :value) in fields.entries)
      if (!EntryPayloadKeys.isMetadata(key)) key: value,
    EntryPayloadKeys.customData: _safeCustomData(payload['custom_data']),
    EntryPayloadKeys.protected:
        (payload['protected'] as Map?)?.cast<String, dynamic>() ??
            <String, dynamic>{},
    EntryPayloadKeys.tags: _normalizeTags(payload['tags']),
    EntryPayloadKeys.expires: payload['expires'] as String?,
    EntryPayloadKeys.attachments: _attachments(payload['attachments']),
  };
}

/// Attachment names and sizes: `[{"name": String, "size": int}]`.
List<Map<String, dynamic>> _attachments(dynamic raw) {
  if (raw is! List) return const <Map<String, dynamic>>[];
  return raw
      .whereType<Map>()
      .map(
        (item) => <String, dynamic>{
          'name': item['name'].toString(),
          // dartify() yields doubles under dart2wasm.
          'size': (item['size'] as num?)?.toInt() ?? 0,
        },
      )
      .toList(growable: false);
}

Map<String, dynamic> _safeCustomData(dynamic raw) {
  final customData = Map<String, dynamic>.from(
    (raw as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{},
  );
  customData.remove('otp');
  return customData;
}

List<String> _normalizeTags(dynamic raw) {
  final values = raw is List ? raw : <dynamic>[if (raw != null) raw];
  return values
      .expand((value) => value.toString().split(RegExp(r'[,;]')))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toList(growable: false);
}
