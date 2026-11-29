import 'dart:convert';

/// A small YAML subset for an article's front matter.
///
/// Full YAML is a dependency and an attack surface for a value the app only
/// ever writes itself, so this reads exactly what [encode] emits plus the
/// common hand-written spellings: `key: value`, quoted strings, and lists as
/// `[a, b]` or a block of `- item` lines. Anything else is left out rather than
/// guessed at, and the body is never touched if the block is malformed.
///
/// Shape: the leading `---` block of a Markdown file, with the keys this app
/// understands:
///
/// ```markdown
/// ---
/// title: "A title: with a colon"
/// summary: ""
/// tags: ["draft", "notes"]
/// folder: "Inbox"
/// draft: true
/// locale: en
/// ---
/// ```
class ArticleFrontMatter {
  const ArticleFrontMatter({this.values = const {}, this.rawBody});

  /// Parsed keys; values are [String], [bool], [List<String>] or [int].
  final Map<String, Object?> values;

  /// The body with the block removed, or null when the document has no front
  /// matter at all.
  final String? rawBody;

  bool get isEmpty => values.isEmpty && rawBody == null;

  String? string(String key) {
    final value = values[key];
    return value is String ? value : null;
  }

  List<String> list(String key) {
    final value = values[key];
    if (value is List) {
      return [
        for (final item in value)
          if (item is String) item,
      ];
    }
    return const [];
  }

  bool? boolean(String key) {
    final value = values[key];
    return value is bool ? value : null;
  }

  /// Splits a document into front matter and body.
  ///
  /// Only a block that starts on the very first line and is closed by a `---`
  /// line counts. A horizontal rule in the middle of an article is therefore
  /// never mistaken for metadata, which is what makes it safe to run this on
  /// every imported Markdown file.
  static ArticleFrontMatter parse(String document) {
    final lines = const LineSplitter().convert(document);
    if (lines.isEmpty || !_isFence(lines.first)) {
      return ArticleFrontMatter(rawBody: document);
    }
    var end = -1;
    for (var i = 1; i < lines.length; i++) {
      if (_isFence(lines[i])) {
        end = i;
        break;
      }
    }
    if (end < 0) return ArticleFrontMatter(rawBody: document);

    final values = <String, Object?>{};
    String? pendingListKey;
    var pendingList = <String>[];
    void flushList() {
      if (pendingListKey != null && pendingList.isNotEmpty) {
        values[pendingListKey!] = List<String>.from(pendingList);
      }
      pendingListKey = null;
      pendingList = <String>[];
    }

    for (final line in lines.sublist(1, end)) {
      final trimmed = line.trimRight();
      if (trimmed.trim().isEmpty) continue;
      if (trimmed.trimLeft().startsWith('- ')) {
        final key = pendingListKey;
        if (key == null) continue;
        pendingList.add(_unquote(trimmed.trimLeft().substring(2).trim()));
        continue;
      }
      flushList();
      final colon = trimmed.indexOf(':');
      if (colon <= 0) continue;
      final key = trimmed.substring(0, colon).trim();
      if (!_isKey(key)) continue;
      final value = trimmed.substring(colon + 1).trim();
      if (value.isEmpty) {
        // A bare `key:` opens a block list; only `- ` lines may follow.
        pendingListKey = key;
        continue;
      }
      values[key] = _scalar(value);
    }
    flushList();

    final body = lines.sublist(end + 1).join('\n');
    return ArticleFrontMatter(values: values, rawBody: body);
  }

  /// Renders [values] as a block that [parse] reads back identically.
  ///
  /// Keys are written in a fixed order, which keeps an exported file stable
  /// across runs (and diffable if the author keeps it in a repository).
  static String encode(Map<String, Object?> values) {
    final buffer = StringBuffer('---\n');
    for (final key in values.keys) {
      final value = values[key];
      if (value == null) continue;
      if (value is List<String>) {
        if (value.isEmpty) continue;
        buffer.writeln('$key: [${value.map(_quoteList).join(', ')}]');
      } else if (value is String) {
        if (value.isEmpty) continue;
        buffer.writeln('$key: ${_quote(value)}');
      } else {
        buffer.writeln('$key: $value');
      }
    }
    buffer.writeln('---\n');
    return buffer.toString();
  }

  static bool _isFence(String line) => line.trimRight() == '---';

  static bool _isKey(String key) =>
      RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(key);

  static Object? _scalar(String value) {
    if (value.startsWith('[') && value.endsWith(']')) {
      final inner = value.substring(1, value.length - 1).trim();
      if (inner.isEmpty) return List<String>.empty();
      return [
        for (final part in inner.split(','))
          if (part.trim().isNotEmpty) _unquote(part.trim()),
      ];
    }
    final unquoted = _unquote(value);
    if (unquoted == value) {
      // Unquoted: recognise the two literals this app writes.
      if (value == 'true') return true;
      if (value == 'false') return false;
      final number = int.tryParse(value);
      if (number != null) return number;
    }
    return unquoted;
  }

  static String _unquote(String value) {
    if (value.length >= 2) {
      final first = value[0];
      final last = value[value.length - 1];
      if (first == '"' && last == '"') {
        // JSON unescaping handles every escape encode() writes (\\, \", \n).
        try {
          final decoded = jsonDecode(value);
          if (decoded is String) return decoded;
        } on FormatException {
          return value.substring(1, value.length - 1);
        }
      }
      if (first == "'" && last == "'") {
        return value.substring(1, value.length - 1).replaceAll("''", "'");
      }
    }
    return value;
  }

  static String _quote(String value) {
    // Always quoted: a title is free text, and an unquoted one that happens to
    // read `true` or `12` would come back as a bool or a number.
    return jsonEncode(value);
  }

  static String _quoteList(String value) {
    // Bare when unambiguous, quoted otherwise. A comma always needs quoting.
    if (value.trim() == value &&
        value.isNotEmpty &&
        !value.contains(',') &&
        !value.contains('[') &&
        !value.contains(']') &&
        !RegExp(r'^[\d.]+$').hasMatch(value) &&
        value != 'true' &&
        value != 'false') {
      return value;
    }
    return jsonEncode(value);
  }
}
