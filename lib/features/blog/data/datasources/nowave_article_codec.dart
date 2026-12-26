import 'dart:convert';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/error/exceptions.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:uuid/uuid.dart';

/// Codec between the app's plain-text article body and the no-wave
/// `contentBlocks` document (version 0: plain text, no inline marks).
///
/// The server contract (verified against `apps/api/src/domain/article.ts`):
/// - 1-200 blocks, every block carries a unique `id` (1-100 chars),
/// - `paragraph`/`heading`/`quote` need non-empty `text` (<= 20000 chars),
/// - `image` needs `src` (site-relative or http(s), <= 2048) and a string
///   `alt` (<= 1000),
/// - unknown fields are rejected.
///
/// Mapping rules for this app:
/// - the article body's blank-line-separated passages become `paragraph`
///   blocks (internal single newlines are preserved inside a block),
/// - the cover image becomes the leading `image` block; on the way back
///   the first image block is the cover and every other block contributes
///   plain text.

/// Result of flattening content blocks back into the app's model.
class ExtractedBlogContent {
  const ExtractedBlogContent({required this.content, required this.coverUrl});

  final String content;
  final String coverUrl;
}

/// Whether the current plain editor can rebuild the server's body without
/// dropping structured block types, inline formatting or image metadata.
/// Unknown versions and shapes fail closed. Block IDs are regenerated when
/// writing; this check does not provide concurrent edit detection.
bool supportsPlainEditor({
  required Object? version,
  required List<Map<String, dynamic>> blocks,
}) {
  if (version is! int || version != 0 || blocks.isEmpty) return false;
  var hasParagraph = false;
  for (var index = 0; index < blocks.length; index++) {
    final block = blocks[index];
    if (block['type'] == 'paragraph') {
      const allowed = {'id', 'type', 'text'};
      final text = block['text'];
      if (block.keys.any((key) => !allowed.contains(key)) ||
          text is! String ||
          text.isEmpty ||
          text != text.trim() ||
          RegExp(r'\n[ \t]*\n').hasMatch(text)) {
        return false;
      }
      hasParagraph = true;
    } else if (block['type'] == 'image') {
      const allowed = {'id', 'type', 'src', 'alt', 'caption'};
      if (index != 0 ||
          block.keys.any((key) => !allowed.contains(key)) ||
          block['src'] is! String ||
          (block['src'] as String).isEmpty ||
          block['alt'] != '' ||
          (block['caption'] != null && block['caption'] != '')) {
        return false;
      }
    } else {
      return false;
    }
  }
  return hasParagraph;
}

/// Splits the plain-text body into paragraphs, bounding each block below
/// the server's per-block text limit.
List<String> splitContentParagraphs(String content) {
  // The limit has a long name; a local alias keeps the arithmetic below
  // readable without repeating the full path on every line.
  const limit = AppLimits.articleBlockMaxTextLength;
  final passages = content
      .split(RegExp(r'\n[ \t]*\n'))
      .map((passage) => passage.trim())
      .where((passage) => passage.isNotEmpty)
      .toList();
  if (passages.isEmpty) return const [];

  final bounded = <String>[];
  for (final passage in passages) {
    if (passage.length <= limit) {
      bounded.add(passage);
      continue;
    }
    // Over the limit: fall back to splitting on single newlines, then hard
    // chunk whatever remains. Such input is far outside anything the
    // editor produces, but it must not crash.
    final lines = passage.split('\n');
    final buffer = StringBuffer();
    for (final line in lines) {
      if (buffer.isNotEmpty && buffer.length + 1 + line.length > limit) {
        bounded.add(buffer.toString());
        buffer.clear();
      }
      if (buffer.isNotEmpty) buffer.write('\n');
      buffer.write(line);
    }
    if (buffer.isNotEmpty) bounded.add(buffer.toString());
  }
  // Hard-chunk anything still over the limit (a single very long line).
  if (bounded.any((block) => block.length > limit)) {
    final result = <String>[];
    for (final block in bounded) {
      for (var start = 0; start < block.length; start += limit) {
        final end = (start + limit) < block.length
            ? start + limit
            : block.length;
        result.add(block.substring(start, end));
      }
    }
    return result;
  }
  return bounded;
}

/// Builds the contentBlocks document for an upload/update.
///
/// [coverUrl] is the immutable media URL of the freshly uploaded cover, or
/// null when the article has no cover. Throws a validation [ServerException]
/// when the body has no publishable text.
List<Map<String, dynamic>> blogToContentBlocks({
  required String content,
  String? coverUrl,
}) {
  final paragraphs = splitContentParagraphs(content);
  if (paragraphs.isEmpty) {
    throw const ServerException(
      '正文不能为空',
      kind: FailureKind.validation,
      code: 'article.emptyBody',
    );
  }
  final uuid = const Uuid();
  final blocks = <Map<String, dynamic>>[
    if (coverUrl != null && coverUrl.isNotEmpty)
      <String, dynamic>{
        'id': uuid.v4(),
        'type': 'image',
        'src': coverUrl,
        'alt': '',
      },
    for (final paragraph in paragraphs)
      <String, dynamic>{
        'id': uuid.v4(),
        'type': 'paragraph',
        'text': paragraph,
      },
  ];
  return blocks;
}

/// The `contentBlocks` and `contentBlocksVersion` an article write sends.
Object? _canonicalizeBlockValue(Object? value) {
  if (value is List) {
    return value.map(_canonicalizeBlockValue).toList(growable: false);
  }
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in keys) key: _canonicalizeBlockValue(value[key]),
    };
  }
  return value;
}

String _blockSignature(Map<String, dynamic> block) {
  final content = <String, Object?>{
    for (final entry in block.entries)
      if (entry.key != 'id') entry.key: entry.value,
  };
  return jsonEncode(_canonicalizeBlockValue(content));
}

/// Reconciles outgoing `contentBlocks` IDs against [previousBlocks] so mobile
/// updates preserve server-assigned block IDs for unchanged blocks.
///
/// Mirrors the API's `preserveStableBlockIds` contract:
/// 1. Honors any outgoing block ID that already exists in [previousBlocks].
/// 2. Reuses an unclaimed stored block ID when an outgoing block has an
///    identical content signature.
/// 3. Keeps the outgoing ID for new/edited blocks, avoiding collisions with
///    claimed stored IDs.
List<Map<String, dynamic>> preserveStableBlockIds(
  List<Map<String, dynamic>> blocks,
  List<Map<String, dynamic>> previousBlocks,
) {
  if (previousBlocks.isEmpty || blocks.isEmpty) return blocks;

  final previousIdSet = <String>{};
  final previousBySignature = <String, List<String>>{};
  for (final previous in previousBlocks) {
    final previousId = previous['id'];
    if (previousId is! String ||
        previousId.trim().isEmpty ||
        previousId.length > 100) {
      continue;
    }
    previousIdSet.add(previousId);
    final signature = _blockSignature(previous);
    previousBySignature
        .putIfAbsent(signature, () => <String>[])
        .add(previousId);
  }
  if (previousIdSet.isEmpty) return blocks;

  final claimedFromPrevious = <String>{};
  final resolvedIds = <int, String>{};

  for (var index = 0; index < blocks.length; index++) {
    final id = blocks[index]['id'];
    if (id is String &&
        previousIdSet.contains(id) &&
        claimedFromPrevious.add(id)) {
      resolvedIds[index] = id;
    }
  }

  for (var index = 0; index < blocks.length; index++) {
    if (resolvedIds.containsKey(index)) continue;
    final matches = previousBySignature[_blockSignature(blocks[index])];
    if (matches == null) continue;
    while (matches.isNotEmpty) {
      final candidate = matches.removeAt(0);
      if (claimedFromPrevious.add(candidate)) {
        resolvedIds[index] = candidate;
        break;
      }
    }
  }

  final allClaimed = Set<String>.from(claimedFromPrevious);
  return List<Map<String, dynamic>>.generate(blocks.length, (index) {
    final block = blocks[index];
    final preservedId = resolvedIds[index];
    if (preservedId != null) {
      return block['id'] == preservedId
          ? block
          : <String, dynamic>{...block, 'id': preservedId};
    }
    final incomingId = block['id'];
    if (incomingId is String && claimedFromPrevious.contains(incomingId)) {
      var suffix = 2;
      final prefix = incomingId.length > 94
          ? incomingId.substring(0, 94)
          : incomingId;
      var deduped = '$prefix-${suffix++}';
      while (allClaimed.contains(deduped)) {
        deduped = '$prefix-${suffix++}';
      }
      allClaimed.add(deduped);
      return <String, dynamic>{...block, 'id': deduped};
    }
    return block;
  });
}

class ArticleBodyPayload {
  const ArticleBodyPayload({required this.version, required this.blocks});

  final int version;
  final List<Map<String, dynamic>> blocks;
}

/// Builds the body of an article write from the traditional editor's text.
///
/// Text with no formatting at all keeps the version 0 shape the app has
/// always written, byte for byte. As soon as the author uses a heading, a
/// list, a quote, code, an image, a link or an inline mark - or escapes a
/// character - the text is written as a version 1 document, so the web shows
/// the same structure instead of raw Markdown signs.
///
/// Throws a validation [ServerException] when the body has no publishable text.
ArticleBodyPayload articleBodyPayload({
  required String content,
  String? coverUrl,
  List<Map<String, dynamic>>? previousBlocks,
}) {
  final blocks = parseArticleMarkdown(content);
  final plain = splitContentParagraphs(content);
  final unchanged =
      isPlainParagraphs(blocks) &&
      blocks.length == plain.length &&
      [
        for (var index = 0; index < blocks.length; index++)
          (blocks[index] as ArticleTextBlock).text == plain[index],
      ].every((same) => same);
  final previous = previousBlocks ?? const <Map<String, dynamic>>[];
  if (unchanged || blocks.isEmpty) {
    final raw = blogToContentBlocks(content: content, coverUrl: coverUrl);
    return ArticleBodyPayload(
      version: 0,
      blocks: previous.isEmpty ? raw : preserveStableBlockIds(raw, previous),
    );
  }
  final uuid = const Uuid();
  final raw = <Map<String, dynamic>>[
    if (coverUrl != null && coverUrl.isNotEmpty)
      <String, dynamic>{
        'id': uuid.v4(),
        'type': 'image',
        'src': coverUrl,
        'alt': '',
      },
    for (final block in blocks) _blockJson(block, uuid.v4()),
  ];
  return ArticleBodyPayload(
    version: 1,
    blocks: previous.isEmpty ? raw : preserveStableBlockIds(raw, previous),
  );
}

Map<String, dynamic> _blockJson(ArticleBlock block, String id) {
  switch (block) {
    case ArticleTextBlock():
      return <String, dynamic>{
        'id': id,
        'type': switch (block.kind) {
          ArticleTextKind.paragraph => 'paragraph',
          ArticleTextKind.heading => 'heading',
          ArticleTextKind.quote => 'quote',
        },
        'text': block.text,
        if (block.kind == ArticleTextKind.heading) 'level': block.level ?? 2,
        if (_isFormatted(block.runs)) 'inlines': _runsJson(block.runs),
      };
    case ArticleListBlock():
      final formatted = block.items.any((item) => _isFormatted(item.runs));
      return <String, dynamic>{
        'id': id,
        'type': 'list',
        'ordered': block.ordered,
        'items': [for (final item in block.items) item.text],
        if (formatted)
          'itemInlines': [for (final item in block.items) _runsJson(item.runs)],
      };
    case ArticleImageBlock():
      return <String, dynamic>{
        'id': id,
        'type': 'image',
        'src': block.src,
        'alt': block.alt,
        if ((block.caption ?? '').isNotEmpty) 'caption': block.caption,
      };
    case ArticleCodeBlock():
      return <String, dynamic>{
        'id': id,
        'type': 'code',
        'language': block.language,
        'code': block.code,
      };
  }
}

bool _isFormatted(List<ArticleInlineRun> runs) =>
    runs.any((run) => run.marks.isNotEmpty || run.href != null);

const _markNames = {
  ArticleInlineMark.bold: 'bold',
  ArticleInlineMark.italic: 'italic',
  ArticleInlineMark.underline: 'underline',
  ArticleInlineMark.strikethrough: 'strikethrough',
  ArticleInlineMark.code: 'code',
};

List<Map<String, dynamic>> _runsJson(List<ArticleInlineRun> runs) => [
  for (final run in normalizeInlineRuns(runs))
    <String, dynamic>{
      'text': run.text,
      if (run.marks.isNotEmpty)
        'marks': [
          for (final mark in ArticleInlineMark.values)
            if (run.marks.contains(mark)) _markNames[mark],
        ],
      if (run.href != null) 'href': run.href,
    },
];

/// Flattens a contentBlocks document back into the app's plain-text body
/// and picks the first image block as the cover.
ExtractedBlogContent extractBlogContent(List<Map<String, dynamic>> blocks) {
  final coverUrl = blocks
      .where((block) => block['type'] == 'image')
      .map((block) => block['src'] is String ? block['src'] as String : '')
      .firstWhere((src) => src.isNotEmpty, orElse: () => '');

  final parts = <String>[];
  for (final block in blocks) {
    switch (block['type']) {
      case 'paragraph':
      case 'heading':
      case 'quote':
        final rawText = block['text'];
        final text = rawText is String ? rawText.trim() : '';
        if (text.isNotEmpty) parts.add(text);
      case 'list':
        final rawItems = block['items'];
        final items = (rawItems is List ? rawItems : const [])
            .whereType<String>()
            .where((item) => item.trim().isNotEmpty);
        if (items.isNotEmpty) parts.add(items.join('\n'));
      case 'code':
        final rawCode = block['code'];
        final code = rawCode is String ? rawCode.trim() : '';
        if (code.isNotEmpty) parts.add(code);
      case 'image':
        // The first image is the cover; later ones degrade to captions.
        final rawCaption = block['caption'];
        final caption = rawCaption is String ? rawCaption.trim() : '';
        if (caption.isNotEmpty) parts.add(caption);
      default:
        break;
    }
  }
  return ExtractedBlogContent(content: parts.join('\n\n'), coverUrl: coverUrl);
}
