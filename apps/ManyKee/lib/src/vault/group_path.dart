/// The group path shown beside a search result.
///
/// The shared vault state starts every path with a literal `Root` segment.
/// The app calls that group "Vault root" and every entry lives under it, so
/// the segment is dropped, and an entry directly in the root says so by name.
String displayGroupPath(String breadcrumb) {
  const root = 'Root';
  const separator = ' > ';
  if (breadcrumb == root) return 'Vault root';
  if (breadcrumb.startsWith('$root$separator')) {
    return breadcrumb.substring(root.length + separator.length);
  }
  return breadcrumb;
}
