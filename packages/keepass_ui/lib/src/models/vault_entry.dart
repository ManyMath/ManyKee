class VaultEntry {
  final String uuid;
  final String title;
  final String username;
  final String url;
  final String? groupUuid;
  final String? breadcrumb;
  final Set<String> protectedFields;

  /// When the entry expires, in UTC, or null if it does not.
  final DateTime? expires;

  VaultEntry({
    required this.uuid,
    required this.title,
    required this.username,
    required this.url,
    this.groupUuid,
    this.breadcrumb,
    this.protectedFields = const <String>{},
    this.expires,
  });

  /// Whether the entry has expired by [now].
  bool isExpiredAt(DateTime now) =>
      expires != null && !expires!.isAfter(now.toUtc());

  bool get titleProtected => protectedFields.contains('Title');
  bool get usernameProtected => protectedFields.contains('UserName');
  bool get urlProtected => protectedFields.contains('URL');

  factory VaultEntry.fromMap(
    Map<String, dynamic> map, {
    String? groupUuid,
    String? breadcrumb,
  }) {
    final rawProtected = map['protected'];
    final protectedFields = rawProtected is Map
        ? rawProtected.entries
            .where((entry) => entry.value == true)
            .map((entry) => entry.key.toString())
            .toSet()
        : const <String>{};
    return VaultEntry(
      uuid: map['uuid'] as String? ?? '',
      title: map['title'] as String? ?? '',
      username: map['username'] as String? ?? '',
      url: map['url'] as String? ?? '',
      groupUuid: groupUuid,
      breadcrumb: breadcrumb,
      protectedFields: protectedFields,
      expires: switch (map['expires']) {
        final String text => DateTime.tryParse(text)?.toUtc(),
        _ => null,
      },
    );
  }
}
