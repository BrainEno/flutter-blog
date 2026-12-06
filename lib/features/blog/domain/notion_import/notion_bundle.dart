import 'dart:convert';

/// The bundle snapshot lives in a file of its own because it is the one type
/// every layer of the import needs: the plan validates it, the Markdown
/// converter builds it, the ZIP reader counts against it, and the repository
/// submits it. When it sat next to the report types, the plan had to import
/// the report types to name it, and the report types had to import the plan
/// to name the plan - a cycle between two files that never meant to know
/// each other. A type that half the domain depends on belongs below the
/// domain, not beside it.

/// A validated, deeply immutable bundle snapshot. It is never persisted.
/// Deep immutability is important because a server plan binds the full bundle,
/// including unknown fields, and no caller may mutate it after preview.
class NotionBundle {
  NotionBundle._(this.json);
  final Map<String, dynamic> json;

  static const maxRequestBytes = 8 * 1024 * 1024;
  static const maxPages = 200;

  static NotionBundle parse(String input) {
    // Avoid decoding a huge paste; also account for the request envelope below.
    if (utf8.encode(input).length > maxRequestBytes) {
      throw const FormatException('size');
    }
    final dynamic decoded = jsonDecode(
      input.replaceFirst(RegExp(r'^\uFEFF'), ''),
    );
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != 1 ||
        decoded['pages'] is! List) {
      throw const FormatException('bundle');
    }
    final pages = decoded['pages'] as List;
    if (pages.length > maxPages) throw const FormatException('pages');
    for (final page in pages) {
      if (page is! Map<String, dynamic> ||
          page['id'] is! String ||
          (page['id'] as String).isEmpty ||
          page['properties'] is! Map<String, dynamic> ||
          page['blocks'] is! List) {
        throw const FormatException('page');
      }
    }
    final encoded = jsonEncode({'bundle': decoded, 'apply': true});
    if (utf8.encode(encoded).length > maxRequestBytes) {
      throw const FormatException('size');
    }
    return NotionBundle._(_freezeMap(decoded));
  }

  /// Positions are used rather than server report IDs: the server may omit an
  /// invalid translation or scope a filename ID to the signed-in account.
  int get pageCount => (json['pages'] as List).length;

  String pageTitle(int index) {
    final page = (json['pages'] as List)[index] as Map<String, dynamic>;
    final properties = page['properties'] as Map<String, dynamic>;
    for (final property in properties.values) {
      if (property is Map<String, dynamic> && property['type'] == 'title') {
        final parts = property['title'];
        if (parts is! List) return '';
        return parts
            .whereType<Map<String, dynamic>>()
            .map(
              (part) => part['plain_text'] is String
                  ? part['plain_text'] as String
                  : '',
            )
            .join()
            .trim();
      }
    }
    return '';
  }

  /// Retain the source page order, metadata, and relationships unchanged.
  /// Selection is local only; the server still decides whether it is valid.
  NotionBundle selectPages(Set<int> indices) {
    if (indices.isEmpty ||
        indices.any((index) => index < 0 || index >= pageCount)) {
      throw const FormatException('selection');
    }
    final pages = json['pages'] as List;
    return NotionBundle._(
      _freezeMap({
        ...json,
        'pages': [
          for (var i = 0; i < pages.length; i++)
            if (indices.contains(i)) pages[i],
        ],
      }),
    );
  }
}

Map<String, dynamic> _freezeMap(Map<String, dynamic> source) =>
    Map<String, dynamic>.unmodifiable(
      source.map((key, value) => MapEntry(key, _freeze(value))),
    );

dynamic _freeze(dynamic value) {
  if (value is Map<String, dynamic>) return _freezeMap(value);
  if (value is List) return List<dynamic>.unmodifiable(value.map(_freeze));
  return value;
}
