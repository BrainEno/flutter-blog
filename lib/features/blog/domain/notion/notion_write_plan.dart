// What a write back into a Notion table would carry, and what it cannot.
//
// The reading side already learned this lesson (ADR 0016): a workspace builds
// its own table, so the app is told which column is which, and a column that is
// named right can still be the wrong kind of column. Writing is the same
// question with more at stake - a read that fails loses a date from the screen,
// a write that lands in the wrong shape loses an author's words.
//
// So this file answers it in the same place the reading answer lives: in the
// domain, from the map and the table's own schema. It asks for no token and
// sends no request; it says which slots could be written, which cannot, and
// which word would be lost. The client will serialize what this permits and
// nothing more (docs/multi-source-program.md, P2 的第五片).
//
// Deliberately not here: the payload shapes. Those are Notion's API vocabulary
// and belong to `NotionClient`. Putting them in the domain would mean the rule
// "a checkbox cannot hold a date" lives in two files, which is the thing ADR
// 0016 was written against.
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';

/// Why a slot cannot be written into the column the map names for it.
///
/// The reasons stay apart because the cures stay apart, which is the same
/// argument that split `NotionPropertyProblem` in two: a rename cures
/// [NotionWriteBlockReason.columnAbsent], nothing cures
/// [NotionWriteBlockReason.columnReadOnly],
/// [NotionWriteBlockReason.optionMissing] is cured by typing a different word
/// rather than by pointing at a different column, and
/// [NotionWriteBlockReason.optionsNeverRead] is cured by the app reading the
/// table again - a thing the reader can ask for and the writer cannot do alone.
enum NotionWriteBlockReason {
  /// The table has no column of that name.
  columnAbsent,

  /// The column exists and Notion never accepts a write to it: it computes the
  /// value (`formula`, `rollup`, `unique_id`) or fills it itself
  /// (`created_time`, `last_edited_by`, …).
  columnReadOnly,

  /// The column exists and is writable in general, but this type cannot hold
  /// this slot: a checkbox holds no date, a `select` holds one tag where the
  /// article has several.
  columnWrongType,

  /// The column selects from words the table knows (`select`, `status`,
  /// `multi_select`) and the word to write is not among them.
  ///
  /// The cure is a different word, which only the writer can choose. Where each
  /// word came from is carried in [words], because that list is the reader's
  /// answer and not a detail of it.
  optionMissing,

  /// The column selects from words, and the app never read which words it
  /// offers - so no word can be promised, including the one it was asked to
  /// write.
  ///
  /// This is its own value and not a second copy of [optionMissing], and the
  /// reason is the cure: nothing the writer types fixes it, while reading the
  /// table again does. The first version of this enum said the two were "one
  /// answer for a reader", and that was true of the answer the app gives (it
  /// refuses to write either way) and false of the step the reader takes next.
  /// The claim failed when a confirmation screen had to be worded: one sentence
  /// covering both would have sent a reader to retype a tag that was never the
  /// problem, so the split landed in the type as well as in the wording.
  optionsNeverRead,

  /// The column wants a Notion identity (`people`) and the app is holding a
  /// display name.
  needsIdentity,

  /// The column is the table's title column, which already carries the title.
  ///
  /// The reader accepts a `title` column as a summary - a workspace that keeps
  /// its lede there is readable - and writing one back would overwrite the
  /// article's name. That asymmetry is the reason this reason exists.
  wouldOverwriteTitle,
}

/// One slot a write would fill, and the column it would fill it through.
final class NotionWriteTarget {
  const NotionWriteTarget({
    required this.field,
    required this.name,
    required this.type,
  });

  /// The app's name for the slot (`date`, `tags`, …), never a label.
  final String field;

  /// The column to name in the payload.
  final String name;

  /// The type the table declares for it.
  final String type;

  @override
  bool operator ==(Object other) =>
      other is NotionWriteTarget &&
      other.field == field &&
      other.name == name &&
      other.type == type;

  @override
  int get hashCode => Object.hash(field, name, type);

  @override
  String toString() => '$field -> $name ($type)';
}

/// One slot a write would have to leave out, and why.
final class NotionWriteBlock {
  const NotionWriteBlock({
    required this.field,
    required this.name,
    required this.reason,
    this.foundType,
    this.words = const [],
  });

  /// The slot that could not be placed.
  final String field;

  /// The column the map points at, or null when the slot has no name to blame.
  final String? name;

  /// Why it cannot be written.
  final NotionWriteBlockReason reason;

  /// What the column is, when the table has one.
  final String? foundType;

  /// The words at stake, for the reasons that are about a word rather than a
  /// column. A reader deciding what to type needs to know which tag would have
  /// been dropped, and inventing a column name is not the fix.
  final List<String> words;

  @override
  bool operator ==(Object other) =>
      other is NotionWriteBlock &&
      other.field == field &&
      other.name == name &&
      other.reason == reason &&
      other.foundType == foundType &&
      _sameList(other.words, words);

  @override
  int get hashCode =>
      Object.hash(field, name, reason, foundType, Object.hashAll(words));

  @override
  String toString() {
    final found = foundType == null ? '' : '($foundType)';
    return '$field blocked by $reason$found';
  }
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The parts of an article a write back would carry.
///
/// Deliberately not a [Blog]: the entity is what a source handed over, and
/// several of its values are true only for reading. [fromBlog] names them.
final class NotionWriteContent {
  const NotionWriteContent({
    required this.title,
    this.slug,
    this.summary,
    this.tags = const [],
    this.authorName,
    this.date,
  });

  /// What the app holds for an article, minus what a write must not launder.
  ///
  /// * `summary` is left out. `Blog.summary` holds either the lede the author
  ///   wrote or one the app cut from the opening, and sending a cut one back as
  ///   an author's summary would make the app the source of words nobody chose;
  ///   the reader that tells them apart is `articleExcerpt`, and `Blog`'s own
  ///   comment says writes never read it. A caller that has the author's words
  ///   passes them to the plain constructor.
  /// * `slug` is left out. `blog.id` is the slug on the no-wave backend and a
  ///   page id on Notion - two different facts, not one with two names - so a
  ///   write that guessed would address a column that never held it. A caller
  ///   that read a workspace's own slug has it in `NotionMappedArticle.slug`.
  /// * the publish flag is not a field of this type at all. `Blog.isDraft` is
  ///   derived from a status column whose option names belong to the workspace,
  ///   and a `status` property's options cannot be added through the API, so
  ///   "published" has no word to write here; inventing one is the guessing
  ///   ADR 0016 refuses on the reading side.
  factory NotionWriteContent.fromBlog(Blog blog) {
    return NotionWriteContent(
      title: blog.title,
      tags: blog.tags,
      authorName: blog.posterName,
      date: blog.updatedAt,
    );
  }

  /// The title: the one part every table can hold, because Notion marks a title
  /// column and the app follows the mark rather than a name.
  final String title;

  /// The workspace's own slug, when the article was read from one that has it.
  final String? slug;

  /// Words the author wrote as a summary, never a cut one.
  final String? summary;

  /// The tags, in the order the reader sees them.
  final List<String> tags;

  /// The author's display name. A name, not an identity.
  final String? authorName;

  /// The date to write - a day, because that is the granularity `Blog` carries.
  final DateTime? date;

  /// Whether there is anything to put in [field].
  ///
  /// A slot with no value is not a failure, it is nothing to write: the plan
  /// leaves it out rather than reporting a column nobody asked about, which is
  /// the rule `checkNotionPropertyMap` applies to a name that was never typed.
  bool carries(String field) => switch (field) {
    'title' => true,
    'slug' => slug != null && slug!.isNotEmpty,
    'date' => date != null,
    'tags' => tags.isNotEmpty,
    'status' => false,
    'summary' => summary != null && summary!.isNotEmpty,
    'author' => authorName != null && authorName!.isNotEmpty,
    _ => false,
  };
}

/// What writing one article into one table would do.
final class NotionWritePlan {
  const NotionWritePlan({
    required this.targets,
    required this.blocked,
    this.titleColumn,
  });

  /// The slots that can be written, in the app's field order.
  final List<NotionWriteTarget> targets;

  /// The slots that cannot, in the same order, each with its reason.
  final List<NotionWriteBlock> blocked;

  /// The column the table marks as its title, which is where the title goes
  /// whatever the map says. Null means the schema shows no title column at all,
  /// and a table like that cannot receive an article.
  final String? titleColumn;

  /// Whether anything at all could be written.
  ///
  /// An empty plan is a different sentence from a short one: the first means
  /// this table cannot receive the article, the second means it receives
  /// part of it. A caller that shows one message for both says nothing.
  bool get canWrite => targets.isNotEmpty;
}

/// The column types Notion computes for itself, so no write can address them.
///
/// A fact about the table rather than about this app's fields, which is why the
/// reading side and the writing side both read it here: `slug` is read out of a
/// `formula` column (a workspace that builds its slug from a template has one,
/// and reading it is honest) while the same column can never be written. Two
/// copies of that list are two things to keep in step.
Set<String> get notionReadOnlyPropertyTypes => const <String>{
  'formula',
  'rollup',
  'unique_id',
  'verification',
  'created_time',
  'created_by',
  'last_edited_time',
  'last_edited_by',
};

/// The words tags become when they land in a text column.
///
/// It lives with the plan rather than with the serializer because it is part of
/// the answer to "what does this column receive", and the write account has to
/// count the characters a write sends. A rule duplicated between the two is a
/// number shown to a reader that the payload then contradicts.
const String notionTextTagSeparator = ', ';

/// Which types a slot may be written into, when the value fits.
///
/// The sibling of [notionPropertyTypesFor] and deliberately not the same set:
/// what a reader can make sense of and what a writer may hand over are
/// different questions. Every difference narrows the writer, and each has a
/// reason: `tags` drops `select` unless there is exactly one tag, `summary`
/// drops `title`, `slug` drops `formula` and `select`, `author` drops
/// `people`. See
/// [NotionWriteBlockReason] for what the reader is left with instead.
Set<String> notionWritableTypesFor(String field) => switch (field) {
  'title' => const <String>{'title'},
  'date' => const <String>{'date'},
  'tags' => const <String>{'multi_select', 'rich_text'},
  'status' => const <String>{'select', 'status'},
  'summary' => const <String>{'rich_text'},
  'slug' => const <String>{'rich_text'},
  'author' => const <String>{'rich_text'},
  _ => const <String>{},
};

/// The types that only accept a word the table has already been given.
const Set<String> _selectingTypes = <String>{
  'select',
  'status',
  'multi_select',
};

/// Plans a write of [content] into the table described by [columnTypes].
///
/// [columnTypes] is the name-to-type map of a table and [columnOptions] holds
/// the words each selecting column offers under the same keys - the two halves
/// of one `NotionClient.readPropertyColumns` answer (`NotionPropertySchema
/// .types` and `.optionWords`), which is why they are keyed the same way. A
/// selecting column missing from [columnOptions] counts as unknown rather than
/// as empty, which blocks its write: an app that has not read the options
/// cannot promise a word will be accepted.
///
/// The map decides which column answers which slot, except for the title.
/// Notion marks one column per table as its title, and this follows the mark; a
/// configured title name that is not that column is reported as
/// [NotionWriteBlockReason.columnWrongType] rather than being written to, which
/// is the reader's refusal seen from the other side of the API.
NotionWritePlan planNotionArticleWrite({
  required NotionWriteContent content,
  required Map<String, String> columnTypes,
  Map<String, Set<String>> columnOptions = const {},
  NotionPropertyMap map = const NotionPropertyMap(),
}) {
  final titleColumn = _titleColumnOf(columnTypes);
  final targets = <NotionWriteTarget>[];
  final blocked = <NotionWriteBlock>[];

  for (final field in notionPropertyFields) {
    if (!content.carries(field)) continue;

    // The title is asked for first and separately, because it is the one slot
    // whose column the map does not have to name: Notion marks it.
    if (field == 'title') {
      final named = map.title;
      // Either the map named the marked column or it named nothing at all.
      final atMark = named == null || named.isEmpty || named == titleColumn;
      if (titleColumn == null) {
        blocked.add(
          NotionWriteBlock(
            field: 'title',
            name: named,
            reason: NotionWriteBlockReason.columnAbsent,
          ),
        );
      } else if (!atMark) {
        // The workspace was told one column is the title and its table marks
        // another. Writing to the named one would put a title in a place the
        // table does not read as one, and Notion would reject the page.
        blocked.add(
          NotionWriteBlock(
            field: 'title',
            name: named,
            reason: NotionWriteBlockReason.columnWrongType,
            foundType: columnTypes[named],
          ),
        );
      } else {
        targets.add(
          NotionWriteTarget(field: 'title', name: titleColumn, type: 'title'),
        );
      }
      continue;
    }

    // Every other slot is written where the workspace said to write it, or not
    // at all. An unconfigured name is nothing to write - not a column to blame,
    // which is the rule `checkNotionPropertyMap` applies from the other side.
    final column = map.nameFor(field);
    if (column == null || column.isEmpty) continue;

    final type = columnTypes[column];
    if (type == null) {
      blocked.add(
        NotionWriteBlock(
          field: field,
          name: column,
          reason: NotionWriteBlockReason.columnAbsent,
        ),
      );
      continue;
    }
    if (notionReadOnlyPropertyTypes.contains(type)) {
      blocked.add(
        NotionWriteBlock(
          field: field,
          name: column,
          reason: NotionWriteBlockReason.columnReadOnly,
          foundType: type,
        ),
      );
      continue;
    }

    final wrong = _wrongType(
      field: field,
      name: column,
      type: type,
      content: content,
    );
    if (wrong != null) {
      blocked.add(wrong);
      continue;
    }

    final missing = _missingOptions(
      name: column,
      type: type,
      content: content,
      columnOptions: columnOptions,
    );
    if (missing != null) {
      blocked.add(
        NotionWriteBlock(
          field: field,
          name: column,
          reason: missing.reason,
          foundType: type,
          words: missing.words,
        ),
      );
      continue;
    }

    targets.add(NotionWriteTarget(field: field, name: column, type: type));
  }

  return NotionWritePlan(
    targets: List.unmodifiable(targets),
    blocked: List.unmodifiable(blocked),
    titleColumn: titleColumn,
  );
}

/// The column Notion marks as the title, found by type rather than by name.
String? _titleColumnOf(Map<String, String> columnTypes) {
  for (final entry in columnTypes.entries) {
    if (entry.value == 'title') return entry.key;
  }
  return null;
}

/// Why this column's type cannot hold this slot, or null when it can.
NotionWriteBlock? _wrongType({
  required String field,
  required String name,
  required String type,
  required NotionWriteContent content,
}) {
  if (notionWritableTypesFor(field).contains(type)) return null;

  // One tag is not a list, so a select column can carry it. The reader was
  // always willing; the writer is willing only when nothing else would be lost.
  if (field == 'tags' && type == 'select' && content.tags.length == 1) {
    return null;
  }
  if (field == 'summary' && type == 'title') {
    return NotionWriteBlock(
      field: field,
      name: name,
      reason: NotionWriteBlockReason.wouldOverwriteTitle,
      foundType: type,
    );
  }
  if (field == 'author' && type == 'people') {
    return NotionWriteBlock(
      field: field,
      name: name,
      reason: NotionWriteBlockReason.needsIdentity,
      foundType: type,
    );
  }
  return NotionWriteBlock(
    field: field,
    name: name,
    reason: NotionWriteBlockReason.columnWrongType,
    foundType: type,
    // A tags column that cannot hold the list is about those tags, so they are
    // part of the answer and not a detail of it.
    words: field == 'tags' ? content.tags : const [],
  );
}

/// What a selecting column would reject, or null when the write is safe.
///
/// The reason travels with the words. Whether a word is absent or the column was
/// never read is a fact this function is best placed to know - it is the one
/// place holding `columnOptions` - and a caller that had to re-derive it would be
/// answering from outside, which is how the two got conflated here once.
({NotionWriteBlockReason reason, List<String> words})? _missingOptions({
  required String name,
  required String type,
  required NotionWriteContent content,
  required Map<String, Set<String>> columnOptions,
}) {
  if (!_selectingTypes.contains(type)) return null;
  final wanted = content.tags;
  if (wanted.isEmpty) return null;
  final offered = columnOptions[name];
  if (offered == null) {
    // Never read, so never promiseable: every word is at stake.
    return (reason: NotionWriteBlockReason.optionsNeverRead, words: wanted);
  }
  final missing = [
    for (final word in wanted)
      if (!offered.contains(word)) word,
  ];
  if (missing.isEmpty) return null;
  return (reason: NotionWriteBlockReason.optionMissing, words: missing);
}
