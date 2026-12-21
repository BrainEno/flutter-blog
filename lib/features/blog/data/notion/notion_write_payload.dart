// What a write plan says, and what a body's runs say, in the shape the
// Notion API takes.
//
// The plan (`domain/notion/notion_write_plan.dart`) decides *which* slots may
// be written and refuses the rest. This file turns that decision into the
// `properties` object of a create or an update - and nothing else. It sends no
// request, holds no token, and owns no opinion about whether a write should
// happen; it is the serializer the layer above will hand to `NotionClient` when
// the app starts writing.
//
// It lives in the data layer rather than in `NotionClient` for the reason the
// client already gives about filters: "this layer has no opinion about what a
// filter is". The client transports JSON maps; knowing that a tag is a
// `multi_select` entry named `诗歌` is a fact about articles, which is what this
// feature is for. And it is not in the domain either: `check_core_dependencies`
// puts `lib/core/` below the features, so the client may not import a domain
// type, and a serializer that took a `NotionWritePlan` as its argument would
// have to be handed the slot rules again as its own parameters - a second home
// for one rule. The data layer can read both halves, so the rule keeps one.
//
// The rule this file exists to keep: **the payload key is the column type**.
// Notion nests a value under a key named after the type it is written as
// (`{"Tags": {"multi_select": [...]}}`), and every type the write table admits
// is already its own key. So a target's `type` is not a detail a caller has to
// remember - it is the key. A serializer that hard-coded field names
// instead would be a second place to keep in step with the type table, which is
// the drift ADR 0016 was written against.
import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';

/// The tags a text column holds, written the way the reader splits them.
///
/// `NotionArticleMapper` reads a `rich_text` tag column by splitting on `,` and
/// trimming each piece, so joining with `, ` round-trips: it is what the reader
/// would have to say to produce the same list. A workspace owner reading the
/// cell sees prose, not a JSON fragment.

/// The `properties` object a write plan says to send.
///
/// Keys are column names, exactly as the schema spelled them; values are
/// Notion's write shapes. A slot that is not in [NotionWritePlan.targets] is
/// absent here - that is the whole point of the plan, and a caller that wanted
/// the column anyway should argue with the plan, not with this file.
///
/// An empty map means the plan allowed nothing, which is a different fact from
/// a short one: [NotionWritePlan.canWrite] says which, and a caller must ask
/// before sending. An empty `properties` on a create is how a page ends up
/// untitled.
///
/// Throws an [ArgumentError] when a slot the plan allowed has no value to put
/// in it, and when a title is blank: both mean the plan and the content
/// disagree, and writing either would lose words with no error to read after.
Map<String, dynamic> notionWriteProperties({
  required NotionWritePlan plan,
  required NotionWriteContent content,
}) {
  final properties = <String, dynamic>{};
  for (final target in plan.targets) {
    properties[target.name] = _valueFor(target, content);
  }
  return properties;
}

/// The write shape of one target: the key is the type, the value is the words.
Map<String, dynamic> _valueFor(
  NotionWriteTarget target,
  NotionWriteContent content,
) {
  switch (target.field) {
    case 'title':
      // Trimmed, and the reader is why: `_titleTextOf` trims what it reads, so
      // a name written with spaces around it would come back different from the
      // one that went in.
      final title = content.title.trim();
      if (title.isEmpty) {
        // Notion would answer this with a page that has no name, and an article
        // with no name is an article no reader can find again.
        throw ArgumentError.value(
          content.title,
          'content.title',
          'a write plan offered a title column for an article with no title',
        );
      }
      return <String, dynamic>{target.type: notionRichTextItems(title)};
    case 'tags':
      return <String, dynamic>{target.type: _tagsValue(target, content)};
    case 'date':
      final date = content.date;
      if (date == null) {
        throw ArgumentError.value(
          date,
          'content.date',
          'a write plan offered a date column for content with no date',
        );
      }
      return <String, dynamic>{
        target.type: <String, dynamic>{'start': _dayOf(date)},
      };
    case 'slug':
      return <String, dynamic>{
        target.type: notionRichTextItems(_required(content.slug, 'slug')),
      };
    case 'summary':
      return <String, dynamic>{
        target.type: notionRichTextItems(_required(content.summary, 'summary')),
      };
    case 'author':
      return <String, dynamic>{
        target.type: notionRichTextItems(
          _required(content.authorName, 'author'),
        ),
      };
    default:
      // A target for a slot this file does not know how to write is not a
      // surprise to be papered over: the plan came from the same field list, so
      // the two files have drifted and one of them is wrong.
      throw ArgumentError.value(
        target.field,
        'target.field',
        'no write shape is known for this slot',
      );
  }
}

/// The value a tag column takes, in the shape its own type asks for.
Object _tagsValue(NotionWriteTarget target, NotionWriteContent content) {
  final tags = content.tags;
  if (tags.isEmpty) {
    throw ArgumentError.value(
      tags,
      'content.tags',
      'a write plan offered a tag column for content with no tags',
    );
  }
  switch (target.type) {
    case 'multi_select':
      // Typed as `dynamic` values on purpose: a caller that hands this to
      // `jsonEncode` does not care, and one that reads it back expects one map
      // shape for every type of column.
      return <Map<String, dynamic>>[
        for (final tag in tags) <String, dynamic>{'name': tag},
      ];
    case 'select':
      // Only reachable with one tag: the plan blocks a `select` column that
      // have to drop one, so this is the whole list and not the first of it.
      return <String, dynamic>{'name': tags.single};
    default:
      return notionRichTextItems(tags.join(notionTextTagSeparator));
  }
}

/// Rich text items for [text], split at Notion's own length limit.
///
/// The split counts UTF-16 units, which is what Notion counts and what Dart's
/// [String.length] already measures - so an emoji costs 2 here as it does
/// there. A pair is never cut in half: half a surrogate is not a character, and
/// Notion would reject the item rather than join it back.
List<Map<String, dynamic>> notionRichTextItems(String text) {
  if (text.isEmpty) return const [];
  if (text.length <= AppLimits.notionRichTextMaxUnits) return [_textItem(text)];
  return [for (final piece in _pieces(text)) _textItem(piece)];
}

/// The marked runs of the app's body, as rich text items.
///
/// The app's five marks - bold, italic, underline, strikethrough, code - are
/// Notion's five annotations, so the list needs no translation table and no
/// opinion about what emphasis means. An unmarked run sends no `annotations`
/// key: every one of Notion's is false by default, and writing five false flags
/// for every word would make the payload harder to read for no other reason.
///
/// A link is written as `text.link.url`, which is what a write takes; the
/// `href` this app's reader looks for is one Notion adds when it answers, which
/// is why the round-trip test supplies it rather than the payload.
///
/// A run longer than one item is cut into items that all keep its marks, so the
/// emphasis survives the cut as the words do.
List<Map<String, dynamic>> notionRichTextItemsForRuns(
  List<ArticleInlineRun> runs,
) {
  final items = <Map<String, dynamic>>[];
  for (final run in runs) {
    if (run.text.isEmpty) continue;
    final annotations = _annotationsOf(run.marks);
    final link = run.href;
    final hasLink = link != null && link.isNotEmpty;
    for (final piece in _pieces(run.text)) {
      items.add(<String, dynamic>{
        'type': 'text',
        'text': <String, dynamic>{
          'content': piece,
          if (hasLink) 'link': <String, dynamic>{'url': link},
        },
        // `?annotations` is a null-aware map element: the entry is absent when
        // the value is null, which is exactly what "no marks" has to mean here.
        'annotations': ?annotations,
      });
    }
  }
  return items;
}

Map<String, dynamic>? _annotationsOf(Set<ArticleInlineMark> marks) {
  if (marks.isEmpty) return null;
  return <String, dynamic>{
    for (final entry in _annotationNames.entries)
      if (marks.contains(entry.key)) entry.value: true,
  };
}

/// The app's marks and Notion's names for them. Both lists are closed, and this
/// is the only place either is spelled twice.
const Map<ArticleInlineMark, String> _annotationNames = {
  ArticleInlineMark.bold: 'bold',
  ArticleInlineMark.italic: 'italic',
  ArticleInlineMark.underline: 'underline',
  ArticleInlineMark.strikethrough: 'strikethrough',
  ArticleInlineMark.code: 'code',
};

/// [text] in prefixes Notion takes as one item, in order, nothing dropped.
List<String> _pieces(String text) {
  final pieces = <String>[];
  var rest = text;
  while (rest.isNotEmpty) {
    final cut = _cutAtLimit(rest);
    pieces.add(cut);
    rest = rest.substring(cut.length);
  }
  return pieces;
}

Map<String, dynamic> _textItem(String text) => <String, dynamic>{
  'type': 'text',
  'text': <String, dynamic>{'content': text},
};

/// The longest prefix of [text] Notion takes in one item.
String _cutAtLimit(String text) {
  if (text.length <= AppLimits.notionRichTextMaxUnits) return text;
  var cut = AppLimits.notionRichTextMaxUnits;
  // A low surrogate at the cut means the pair started one unit earlier, and
  // cutting there would leave one half in each item. The `cut > 1` keeps this
  // function total: whatever the limit is set to, at least one unit is taken,
  // so the caller's loop always moves forward.
  if (cut > 1 && _isLowSurrogate(text.codeUnitAt(cut))) cut -= 1;
  return text.substring(0, cut);
}

bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// The day a date falls on, as Notion writes one: `YYYY-MM-DD`, no time.
///
/// A day and not a timestamp, because that is the granularity `Blog` carries -
/// the entity holds an `updatedAt` for an article whose own date column may be
/// a day, and a time written back is an accuracy the workspace never gave.
/// The local day, for the same reason: it is the day the reader was shown.
String _dayOf(DateTime date) {
  // The UTC day, deliberately, and not the day the device happens to be in:
  // every date this app hands over is an instant read back from `authored_at`
  // (`SqliteLocalArticleStore._readTime` builds it `isUtc: true`), and a date
  // only front matter - `date: 2024-03-01`, which Dart parses as midnight UTC -
  // names a calendar day, not a moment in somebody's zone. Formatting the local
  // fields instead would turn that same row into 2024-02-29 on a UTC-5 device,
  // so a writer's publication day would depend on where they happened to be
  // standing when the app sent it.
  final day = date.toUtc();
  final month = day.month.toString().padLeft(2, '0');
  final datePart = day.day.toString().padLeft(2, '0');
  return '${day.year.toString().padLeft(4, '0')}-$month-$datePart';
}

String _required(String? value, String field) {
  if (value == null || value.isEmpty) {
    throw ArgumentError.value(
      value,
      'content.$field',
      'a write plan offered a column for content with no $field',
    );
  }
  return value;
}
