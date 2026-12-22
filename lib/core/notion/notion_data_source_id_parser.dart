/// Normalizes a user-pasted Notion database / data-source identifier or URL.
///
/// Notion users typically copy a full page URL from the browser address bar
/// (such as `https://www.notion.so/workspace/My-Blog-0123456789abcdef0123456789abcdef?v=...`)
/// rather than hunting for the raw 32-character UUID. The `?v=` query parameter
/// is a *view* ID, not the database/data-source ID, so the parser inspects the
/// URL path segments first and ignores query parameters and fragments.
///
/// Pure Dart: safe to run on every keystroke, paste, save, or unit test without
/// touching network or storage.
library;

/// Why a candidate string could not be turned into a Notion data-source ID.
enum NotionDataSourceIdIssue {
  /// The field was blank or whitespace-only.
  empty,

  /// The input looked like a URL on a host other than Notion.
  unrecognizedHost,

  /// No valid 32-hex UUID could be found in the input or URL path.
  invalidFormat,
}

/// The outcome of parsing a user-supplied Notion data-source identifier.
class NotionDataSourceIdParseResult {
  const NotionDataSourceIdParseResult._({
    this.normalizedId,
    this.extractedFromUrl = false,
    this.issue,
  });

  const NotionDataSourceIdParseResult.valid(
    String id, {
    bool extractedFromUrl = false,
  }) : this._(normalizedId: id, extractedFromUrl: extractedFromUrl);

  const NotionDataSourceIdParseResult.invalid(NotionDataSourceIdIssue issue)
    : this._(issue: issue);

  /// Canonical lowercase dashed UUID (`8-4-4-4-12`), or null when invalid.
  final String? normalizedId;

  /// True when the ID was extracted from a `notion.so` / `notion.site` URL
  /// rather than pasted as a standalone UUID.
  final bool extractedFromUrl;

  /// Non-null when [normalizedId] is null.
  final NotionDataSourceIdIssue? issue;

  bool get isValid => normalizedId != null;
}

final RegExp _dashedUuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

final RegExp _compactHexPattern = RegExp(r'^[0-9a-fA-F]{32}$');

/// Matches a 32-hex ID at the end of a Notion URL path segment (optionally
/// preceded by a slug and hyphen, e.g. `My-Posts-0123456789abcdef0123456789abcdef`),
/// or a dashed UUID as the segment itself.
final RegExp _segmentTrailingCompactHex = RegExp(r'(?:^|-)([0-9a-fA-F]{32})$');

final RegExp _segmentTrailingDashedUuid = RegExp(
  r'(?:^|-)([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})$',
);

/// Parses and normalizes [raw] into a canonical lowercase dashed Notion UUID.
///
/// Accepted inputs:
/// - Canonical dashed UUID: `01234567-89ab-cdef-0123-456789abcdef`
/// - Compact 32-hex ID: `0123456789abcdef0123456789abcdef`
/// - Notion URLs on `notion.so`, `www.notion.so`, or `*.notion.site` (with or
///   without scheme, slug prefix, `?v=...` view param, or `#fragment`).
NotionDataSourceIdParseResult parseNotionDataSourceId(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const NotionDataSourceIdParseResult.invalid(
      NotionDataSourceIdIssue.empty,
    );
  }

  // 1. Direct dashed UUID or compact 32-hex identifier.
  if (_dashedUuidPattern.hasMatch(trimmed)) {
    return NotionDataSourceIdParseResult.valid(trimmed.toLowerCase());
  }
  if (_compactHexPattern.hasMatch(trimmed)) {
    return NotionDataSourceIdParseResult.valid(_formatDashedUuid(trimmed));
  }

  // 2. Candidate Notion URL (with or without explicit https:// scheme).
  final maybeUri = _parseCandidateUri(trimmed);
  if (maybeUri != null && maybeUri.host.isNotEmpty) {
    if (!_isNotionHost(maybeUri.host)) {
      return const NotionDataSourceIdParseResult.invalid(
        NotionDataSourceIdIssue.unrecognizedHost,
      );
    }
    final extracted = _extractIdFromPathSegments(maybeUri.pathSegments);
    if (extracted != null) {
      return NotionDataSourceIdParseResult.valid(
        extracted,
        extractedFromUrl: true,
      );
    }
    return const NotionDataSourceIdParseResult.invalid(
      NotionDataSourceIdIssue.invalidFormat,
    );
  }

  return const NotionDataSourceIdParseResult.invalid(
    NotionDataSourceIdIssue.invalidFormat,
  );
}

Uri? _parseCandidateUri(String input) {
  final lower = input.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return Uri.tryParse(input);
  }
  if (lower.contains('notion.so/') || lower.contains('notion.site/')) {
    return Uri.tryParse('https://$input');
  }
  return null;
}

bool _isNotionHost(String host) {
  final normalized = host.toLowerCase();
  return normalized == 'notion.so' ||
      normalized.endsWith('.notion.so') ||
      normalized == 'notion.site' ||
      normalized.endsWith('.notion.site');
}

String? _extractIdFromPathSegments(List<String> segments) {
  // Walk from the last non-empty path segment backward so workspace slugs
  // earlier in the URL never shadow the database/page segment.
  for (var i = segments.length - 1; i >= 0; i--) {
    final segment = segments[i].trim();
    if (segment.isEmpty) continue;

    final dashedMatch = _segmentTrailingDashedUuid.firstMatch(segment);
    if (dashedMatch != null) {
      return dashedMatch.group(1)!.toLowerCase();
    }

    final compactMatch = _segmentTrailingCompactHex.firstMatch(segment);
    if (compactMatch != null) {
      return _formatDashedUuid(compactMatch.group(1)!);
    }
  }
  return null;
}

String _formatDashedUuid(String compact32) {
  final hex = compact32.toLowerCase();
  return '${hex.substring(0, 8)}-'
      '${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}
