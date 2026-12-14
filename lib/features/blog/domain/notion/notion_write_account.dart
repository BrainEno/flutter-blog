import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/data/notion/notion_write_payload.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';

// What a write back amounts to, before any request is made.
//
// Three files already know pieces of this. `notion_write_plan.dart` says which
// slots may go to which columns and which cannot; `notion_write_payload.dart`
// turns one slot into the JSON Notion expects; `notion_write_blocks.dart` turns
// the article body into the blocks to append. None of them can answer the
// questions a person in front of the app is actually asking: *what will this
// write, what will it leave out, and how many times will it touch the
// workspace?*
//
// Those are the questions a confirmation screen has to answer, because it is the
// last place a reader can still say no. And the third one - how many requests -
// is not a performance detail. A Notion workspace's quota is shared by every
// integration in it (docs/multi-source-program.md P2, and the reading side
// already holds itself to about three requests a second because of it). A body
// of two hundred blocks is three requests; one that failed to chunk is two
// hundred requests spent on one article, and the reader finds out about that by
// watching the rest of the team's pages fail to load. Nobody can approve a
// request count they were never shown, so the count has to exist before the
// screen does. This file is where it exists.
//
// This is the layer that *composes* the other three, which is why it is allowed
// to import the blocks file and the plan while neither imports the other. It
// adds no knowledge of Notion's shapes of its own - every field name and every
// limit it reports comes from below - and it makes no request.

/// Whether the write names a row that exists or asks the table for a new one.
enum NotionWriteIntent {
  /// An existing row is updated. The blocks already read from that row are
  /// replaced, so the body sent is the whole body.
  update,

  /// A new row is created in the data source.
  create,

  /// The caller never said. It is the answer for an article the app cannot place:
  /// a row read from a source that is no longer selected, an article restored from
  /// the local desk whose source has changed tables since.
  ///
  /// Left unknown rather than guessed at. A write that updates when the reader meant to create leaves
  /// a stale duplicate in the table, and a write that creates when they meant to
  /// update leaves the same article twice under one name - both are discovered
  /// after the fact, by someone reading the table.
  unknown,
}

/// What kind of thing an item of the account is about.
enum NotionAccountItemKind {
  /// One property column of the row.
  property,

  /// The row itself: whether it can be addressed at all, and whether there is
  /// anything to put in it. Answers of this kind are the ones that stop a write,
  /// which is why they are not filed under a slot - a table with no title column
  /// has no slot to blame.
  row,

  /// The article body, counted in blocks.
  body,

  /// The article's picture.
  image,
}

/// How the write treats the thing.
///
/// `blocked` and `degraded` are kept apart because they are different sentences
/// to a reader: "your tags cannot go in this column" and "this heading arrives
/// one level lower than you typed it" do not belong in one list, and a list that
/// mixes them teaches readers to skim the warnings.
enum NotionAccountItemState {
  /// The write carries it.
  written,

  /// The write refuses to carry it, and nothing in this write can change that.
  blocked,

  /// The write carries it differently from how the app holds it.
  degraded,
}

/// Why an item is written, blocked, or degraded.
///
/// Kept separate from [NotionWriteBlockReason] on purpose. That enum is the plan
/// saying what it refused to do, and this one is the whole account's vocabulary:
/// it has to also name the things the plan never looked at - a heading written
/// one level down, an image dropped from the body, a table with no title column.
/// The reasons the two share are carried over by name so a reader of either file
/// finds the other.
enum NotionAccountWhy {
  // Written.
  /// A property column the write fills.
  columnWritten,

  /// The body blocks the write appends.
  bodyWritten,

  // Blocked: the same answers the plan gives.
  /// The table has no column of that name.
  columnAbsent,

  /// The column exists and Notion never accepts a write to it.
  columnReadOnly,

  /// The column exists but cannot hold this value.
  columnWrongType,

  /// A selecting column does not offer the word.
  optionMissing,

  /// A selecting column was never read, so no word can be promised.
  optionsNeverRead,

  /// The column wants a Notion identity and the app holds a display name.
  needsIdentity,

  /// The slot's column is the table's title column.
  wouldOverwriteTitle,

  /// The table shows no title column, so no row can be addressed or named.
  noTitleColumn,

  /// The article carries nothing this table could receive.
  nothingToWrite,

  /// The article has a picture and the row gets no cover from it: a file cannot
  /// be uploaded (there is no upload path yet), and a URL cannot fill a `files`
  /// column. The body may still carry the picture - [NotionAccountItem.count]
  /// says how many times.
  imageNotWritable,

  // Degraded: what the blocks file reported.
  /// A heading arrives at a level other than the one typed, because Notion
  /// offers three heading levels where the dialect has four.
  headingLevelClamped,

  /// A quote's attribution has nowhere to go.
  attributionNotWritten,

  /// An image's alternative text has nowhere to go.
  imageAltNotWritten,

  /// An image block was dropped because its address is not usable from outside
  /// the app.
  imageUrlNotAbsolute,
}

/// One line of the account.
///
/// Immutable, and compared by what it says - a confirmation screen rebuilds this
/// from a recomputed plan on every keystroke, and two rebuilds that say the same
/// thing must not look like a change.
final class NotionAccountItem {
  const NotionAccountItem({
    required this.kind,
    required this.field,
    required this.state,
    required this.why,
    this.name,
    this.detail,
    this.words = const [],
    this.count = 0,
  });

  final NotionAccountItemKind kind;

  /// The app's name for the slot (`date`, `tags`, `body`, `image`), never a
  /// label - the wording belongs to the presentation layer, as everywhere else
  /// in this program.
  final String field;

  final NotionAccountItemState state;
  final NotionAccountWhy why;

  /// The workspace's own column name, when the item is about a column.
  final String? name;

  /// The one short extra fact: the type that was found, the file name to
  /// upload, the heading levels. Never a sentence - sentences are built from
  /// these parts by the wording file, so that both a screen and a log can use
  /// the same words.
  final String? detail;

  /// The words at stake, for a tag or option problem. The list is the reader's
  /// answer, so it is part of the item and not of the detail.
  final List<String> words;

  /// How many things this one line stands for: property rows, or blocks.
  ///
  /// Carrying the number here is what lets a screen say "9 blocks" without
  /// reading the payload, and lets the request quote count what the same
  /// account already showed.
  final int count;

  @override
  bool operator ==(Object other) =>
      other is NotionAccountItem &&
      other.kind == kind &&
      other.field == field &&
      other.state == state &&
      other.why == why &&
      other.name == name &&
      other.detail == detail &&
      other.count == count &&
      _sameList(other.words, words);

  @override
  int get hashCode => Object.hash(
    kind,
    field,
    state,
    why,
    name,
    detail,
    count,
    Object.hashAll(words),
  );

  @override
  String toString() =>
      '$field ${state.name} by $why'
      '${name == null ? '' : '($name)'}'
      '${count == 0 ? '' : ' x$count'}';
}

/// Why one request of the quote is being made.
enum NotionRequestPurpose {
  /// The row's property columns. Always the first request: a row that exists
  /// with the right properties is a row a reader can find, even if the body
  /// never arrives.
  properties,

  /// A chunk of the body, at most [AppLimits.notionBlockChildrenPerRequest]
  /// blocks.
  bodyChunk,
}

/// One request this write would make, and what is in it.
final class NotionRequestPlan {
  const NotionRequestPlan({
    required this.purpose,
    required this.items,
    this.firstBlock = -1,
  });

  final NotionRequestPurpose purpose;

  /// How many things go in this one request: columns, or blocks.
  final int items;

  /// For a body chunk, the index of its first block in the article's block list
  /// - the resume point. `-1` for a request that is not a chunk.
  ///
  /// An index rather than a list of blocks: the blocks are already held by the
  /// [NotionWriteAccount]'s caller, and what a sender needs is where to cut.
  final int firstBlock;

  /// The blocks this request covers, for a chunk.
  int get blockCount => purpose == NotionRequestPurpose.bodyChunk ? items : 0;

  @override
  bool operator ==(Object other) =>
      other is NotionRequestPlan &&
      other.purpose == purpose &&
      other.items == items &&
      other.firstBlock == firstBlock;

  @override
  int get hashCode => Object.hash(purpose, items, firstBlock);

  @override
  String toString() =>
      '${purpose.name}($items'
      '${firstBlock < 0 ? '' : ',#$firstBlock'})';
}

/// The write account: what goes in, what stays out, and what it costs.
///
/// Built from the three layers below it, and validated against them:
/// the property targets come from a [NotionWritePlan], the body blocks from a
/// [NotionBlocksWrite], the request sizes from the limits that file
/// [AppLimits.notionBlockChildrenPerRequest]. It holds no payload of its own, so
/// it cannot drift from what is sent - and it cannot be used to *send*
/// anything, which is the point of building it before the transport exists.
final class NotionWriteAccount {
  /// Describes the write from its parts.
  ///
  /// [blocks] is the article body the app holds, and [body] is that body mapped
  /// by [notionBlockChildren] - both are taken because the account has to report
  /// what was dropped, which only the mapping knows, and where the chunks fall,
  /// which only the original list can say. Passing one and deriving the other
  /// would put the mapping inside this layer, and the mapping is the
  /// data-dependent part.
  ///
  /// [imageFileName] is the name of a picture this app holds as a file - its own
  /// export's, chosen by the editor - and it is the only picture fact taken on
  /// trust. Whether the body carries a picture by URL is not asked for: the mapped
  /// children already say so, and a caller invited to assert it could assert it
  /// wrong, which is how a preview ends up describing a write that never happens.
  factory NotionWriteAccount.from({
    required NotionWriteContent content,
    required NotionWritePlan plan,
    List<ArticleBlock> blocks = const [],
    NotionBlocksWrite? body,
    String? imageFileName,
    NotionWriteIntent? intent,
  }) {
    if (blocks.isNotEmpty && body == null) {
      throw ArgumentError.value(
        body,
        'body',
        'a body was given without mapping it: pass the notionBlockChildren '
            'result for these blocks',
      );
    }
    if (body != null && blocks.isEmpty) {
      throw ArgumentError.value(
        blocks,
        'blocks',
        'a mapped body was given without the blocks it came from',
      );
    }

    final items = <NotionAccountItem>[];
    final requests = <NotionRequestPlan>[];

    // The title column decides everything, because it is the only column that
    // both names a row and identifies one. A table without it cannot be written
    // to at all, whatever else the map found - so that answer is stated first
    // and the rest of the account is built anyway, to show what *would* have
    // gone in. A reader told only "no title column" cannot tell a broken map
    // from a table that has nothing else to receive.
    final titleColumn = plan.titleColumn;
    final canAddress = titleColumn != null;
    if (!canAddress) {
      items.add(
        const NotionAccountItem(
          kind: NotionAccountItemKind.row,
          field: 'title',
          state: NotionAccountItemState.blocked,
          why: NotionAccountWhy.noTitleColumn,
        ),
      );
    }

    // The intent, when the caller did not state it, is read off the row the
    // article came from. That is not this layer's business - the app knows which
    // source a row belongs to - so an unstated intent is reported as unknown and
    // the screen has to ask.
    final stated = intent ?? NotionWriteIntent.unknown;

    // `image` is filtered out rather than left to `carries`: the plan's field
    // list has no picture slot today, and when it grows one the account must
    // still answer about the picture once, in the cover line below, and not twice.
    final propertyTargets = <NotionWriteTarget>[
      for (final target in plan.targets)
        if (target.field != 'image' && content.carries(target.field)) target,
    ];

    for (final target in propertyTargets) {
      items.add(
        NotionAccountItem(
          kind: NotionAccountItemKind.property,
          field: target.field,
          state: NotionAccountItemState.written,
          why: NotionAccountWhy.columnWritten,
          name: target.name,
        ),
      );
    }
    // Nothing is requested under a table with no title column. The lines above
    // still say what the columns would carry, because "your map names no title
    // column" and "your map names nothing else either" are different fixes, and a
    // reader who is shown only the first cannot tell whether the map is one row
    // away from working. But the requests have to agree with the answer, or a
    // screen that counts them shows work the sender will refuse to do.
    if (propertyTargets.isNotEmpty && canAddress) {
      requests.add(
        NotionRequestPlan(
          purpose: NotionRequestPurpose.properties,
          items: propertyTargets.length,
        ),
      );
    }

    for (final block in plan.blocked) {
      items.add(
        NotionAccountItem(
          kind: NotionAccountItemKind.property,
          field: block.field,
          state: NotionAccountItemState.blocked,
          why: _whyOfReason(block.reason),
          name: block.name,
          detail: block.foundType,
          words: block.words,
        ),
      );
    }

    final cover = _coverItem(
      imageFileName: imageFileName,
      children: body?.children ?? const [],
      blocks: blocks,
    );
    if (cover != null) {
      items.add(cover);
    }

    var bodyWritten = 0;
    if (body != null) {
      final children = body.children;
      // Under a table that cannot be addressed the body writes nothing, so the
      // account says so: a line reading "9 blocks written" beside an empty request
      // list is the account contradicting itself, and the number the reader still
      // needs - how big the body is - is in [blocksTotal].
      if (canAddress && children.isNotEmpty) {
        bodyWritten = children.length;
        for (var offset = 0; offset < children.length;) {
          final size = children.length - offset > _maxPerRequest
              ? _maxPerRequest
              : children.length - offset;
          requests.add(
            NotionRequestPlan(
              purpose: NotionRequestPurpose.bodyChunk,
              items: size,
              firstBlock: offset,
            ),
          );
          offset += size;
        }
      }
      if (bodyWritten > 0) {
        items.add(
          NotionAccountItem(
            kind: NotionAccountItemKind.body,
            field: 'body',
            state: NotionAccountItemState.written,
            why: NotionAccountWhy.bodyWritten,
            count: bodyWritten,
          ),
        );
      }
      // Counted per kind instead of listed per block. Five quotes with no
      // place for their attribution are one thing the reader has to know about,
      // not five lines - and a body is exactly the place where a per-item
      // complaint list stops being readable, for the reason ADR 0016 gave about
      // per-row complaints in a list of thirty articles. The blocks file keeps
      // each loss with its own block index for a screen that wants to point at
      // the paragraph; this account keeps the count.
      for (final loss in _rollUpLosses(body.losses).entries) {
        items.add(
          NotionAccountItem(
            kind: NotionAccountItemKind.body,
            field: 'body',
            state: NotionAccountItemState.degraded,
            why: _whyOfLoss(loss.key),
            count: loss.value,
          ),
        );
      }
    }

    if (propertyTargets.isEmpty && bodyWritten == 0) {
      items.add(
        const NotionAccountItem(
          kind: NotionAccountItemKind.row,
          field: 'body',
          state: NotionAccountItemState.blocked,
          why: NotionAccountWhy.nothingToWrite,
        ),
      );
    }

    return NotionWriteAccount._(
      intent: stated,
      items: List.unmodifiable(items),
      requests: List.unmodifiable(requests),
      blocksTotal: blocks.length,
      blocksSent: bodyWritten,
      propertyUnits: _propertyUnits(content, propertyTargets),
      bodyUnits: _bodyUnits(body),
      titleColumn: titleColumn,
    );
  }

  const NotionWriteAccount._({
    required this.intent,
    required this.items,
    required this.requests,
    required this.blocksTotal,
    required this.blocksSent,
    required this.propertyUnits,
    required this.bodyUnits,
    required this.titleColumn,
  });

  /// How many blocks one append accepts. Named once here, and read from the
  /// app's own limits file, so a chunk table that a reader checks against a
  /// screen is checked against the same number the sender will use.
  static const int _maxPerRequest = AppLimits.notionBlockChildrenPerRequest;

  /// Whether the app means to change a row it knows or add one.
  final NotionWriteIntent intent;

  /// Every line of the account: written, blocked and degraded together, in the
  /// order the write thinks about them - the columns that carry the article, the
  /// picture, the body, then what the body mapping had to say.
  ///
  /// Use [written], [blocked] and [degraded] to show one state at a time.
  final List<NotionAccountItem> items;

  /// The requests this write would make, in send order.
  ///
  /// This is the list a confirmation screen shows and a sender walks. It is empty
  /// exactly when [canWrite] is false, and a test asserts that agreement rather
  /// than leaving it to care: a request count that does not match the account a
  /// reader approved is the bug this whole type exists to prevent.
  final List<NotionRequestPlan> requests;

  /// How many blocks the article's body holds, as the app has them.
  final int blocksTotal;

  /// How many of those the write appends.
  final int blocksSent;

  /// The UTF-16 units the property columns carry, and the body.
  ///
  /// Counted here rather than at the screen because this is the layer that knows
  /// which slots actually go out: a rich-text slot that the plan blocked adds no
  /// units, and the number a reader is shown has to be the number the workspace
  /// will see.
  final int propertyUnits;
  final int bodyUnits;

  /// The column the table marks as its title, or null when it marks none.
  ///
  /// Kept because the wording of the two answers differs: a table with no title
  /// column cannot receive an article, and that is a different sentence from any
  /// of the per-slot refusals.
  final String? titleColumn;

  /// The lines the write carries.
  List<NotionAccountItem> get written => _of(NotionAccountItemState.written);

  /// The lines the write cannot carry.
  List<NotionAccountItem> get blocked => _of(NotionAccountItemState.blocked);

  /// The lines the write carries differently.
  List<NotionAccountItem> get degraded => _of(NotionAccountItemState.degraded);

  /// The lines about one slot, whatever they say about it.
  ///
  /// A screen lists by slot, because that is how the reader typed the article:
  /// one row for the tags, one for the date. `tags` can legitimately appear twice
  /// - once blocked for a multi-select column, once degraded for nothing - and
  /// the caller decides whether to show both.
  List<NotionAccountItem> itemsFor(String field) => [
    for (final item in items)
      if (item.field == field) item,
  ];

  /// Whether there is a write to send.
  ///
  /// Read off [requests], and that is the whole point of keeping a request list:
  /// the answer a reader approves is the number of things the app is about to do,
  /// so the two cannot be made apart. An empty list means the account is a
  /// diagnosis and nothing else, for one of two reasons - a table with no title
  /// column, which cannot be addressed, and an article every column of which was
  /// refused, which has nothing to say. Both are in [blocked] as well, with the
  /// reason, because a "no" that cannot be explained is the answer that leaves a
  /// reader stuck.
  ///
  /// Everything else is a partial write, which is a thing a reader can agree to.
  bool get canWrite => requests.isNotEmpty;

  /// Whether the write has to ask the reader before sending.
  ///
  /// True when a row would be created, or when anything at all is missing from
  /// the article. A write that fills every slot of an existing row and touches
  /// nothing else is the one case where asking again is noise - and it is the
  /// only case, so the rule is stated here rather than at the screen, where a
  /// later edit would be free to loosen it.
  bool get asksToConfirm =>
      !canWrite ||
      intent != NotionWriteIntent.update ||
      blocked.isNotEmpty ||
      degraded.isNotEmpty;

  /// The body split into chunks, in send order.
  List<NotionRequestPlan> get bodyChunks => [
    for (final request in requests)
      if (request.purpose == NotionRequestPurpose.bodyChunk) request,
  ];

  /// How many requests this write makes.
  int get requestsTotal => requests.length;

  /// The total UTF-16 units of text the write sends.
  int get richTextUnits => propertyUnits + bodyUnits;

  /// How many whole text items that is, at the per-item ceiling.
  ///
  /// The number matters on its own: a long summary is one block of text the
  /// reader cannot see arriving, and Notion's per-item ceiling is what forces it
  /// into more than one. A screen that showed only "2 requests" for a 6,000-unit
  /// article would be describing the write badly.
  int get richTextItemsEstimate {
    if (richTextUnits == 0) return 0;
    final ceiling = AppLimits.notionRichTextMaxUnits;
    return (richTextUnits + ceiling - 1) ~/ ceiling;
  }

  /// The requests still to send after [sent] have gone out.
  ///
  /// The resume point is always a whole request: a chunk that half-succeeded is
  /// not resumed block by block, because Notion has no idempotency key for an
  /// append and re-sending part of a chunk appends those blocks a second time.
  /// That is why the chunks are listed here in order and the sender counts
  /// requests rather than blocks.
  ///
  /// Throws when [sent] is not a number of requests this account listed - a
  /// caller resuming from a stale count is resuming from a different write.
  List<NotionRequestPlan> remainingAfter(int sent) {
    if (sent < 0 || sent > requests.length) {
      throw ArgumentError.value(
        sent,
        'sent',
        'this account makes ${requests.length} requests, so it cannot resume '
            'after $sent',
      );
    }
    return requests.sublist(sent);
  }

  List<NotionAccountItem> _of(NotionAccountItemState state) => [
    for (final item in items)
      if (item.state == state) item,
  ];

  @override
  String toString() =>
      'NotionWriteAccount(${intent.name}, ${written.length} written, '
      '${blocked.length} blocked, ${degraded.length} degraded, '
      '$requestsTotal requests)';
}

/// What the write does with the article's picture.
///
/// It does not carry one into the cover column, and the two ways of having a
/// picture are answered differently.
///
/// A file the app holds cannot be uploaded, because uploading needs Notion's file
/// API and this app has no write transport at all. So the line is a blocked one
/// and the quote shows no request for it: listing a `file_upload` request would be
/// describing a call no caller can make, which is the kind of confident number that
/// gets a reader to approve something the app then fails to do.
///
/// A URL is not blocked, because the body blocks do carry it - that is the only way
/// a picture reaches Notion today - and what it cannot do is fill a column of type
/// `files`. So the line is a degraded one: the row arrives with its text and no
/// cover. Whether the URL still serves the file is not knowable from here, and the
/// reading side learned what guessing about that costs (a Notion-hosted file URL is
/// signed and dies within a day), which is the reason the app does not try to turn
/// one into a cover.
///
/// [children] is what says a picture went into the body at all, and [blocks] how
/// many the article holds, so a screen can give both halves of the answer: N
/// pictures arrive as links, and the row gets no cover.
NotionAccountItem? _coverItem({
  required String? imageFileName,
  required List<Map<String, dynamic>> children,
  required List<ArticleBlock> blocks,
}) {
  final picturesInBody = children
      .where((child) => child['type'] == 'image')
      .length;
  final picturesHeld = blocks.where((block) => block.type == 'image').length;
  if (imageFileName == null && picturesInBody == 0 && picturesHeld == 0) {
    return null;
  }

  // A file the app is holding is the one case that is blocked whatever the body
  // does: the reader chose that picture for the row, and the row cannot take it.
  // Otherwise the pictures that reached the body make this a degradation -
  // something arrives, just not as a cover - and only an article whose pictures
  // could not be written at all (relative addresses, no file) is a refusal.
  final state = imageFileName != null || picturesInBody == 0
      ? NotionAccountItemState.blocked
      : NotionAccountItemState.degraded;
  return NotionAccountItem(
    kind: NotionAccountItemKind.image,
    field: 'image',
    state: state,
    why: NotionAccountWhy.imageNotWritable,
    detail: imageFileName ?? (picturesInBody > 0 ? 'external' : null),
    count: picturesInBody,
  );
}

/// The body's losses, counted per kind, in the order the first of each appeared.
///
/// Order is kept because the reader's eye follows the body: a heading clamp that
/// happens first should be the first line, whatever the grouping did to the rest.
Map<NotionBlockLossKind, int> _rollUpLosses(List<NotionBlockLoss> losses) {
  final counts = <NotionBlockLossKind, int>{};
  for (final loss in losses) {
    counts[loss.kind] = (counts[loss.kind] ?? 0) + 1;
  }
  return counts;
}

/// The characters the property columns carry, as the serializer will send them.
///
/// This is the same sum the payload would make of its rich-text items, and it is
/// computed from the content rather than from the payload because this layer may
/// not depend on the data layer. The rules that make them equal are tested in
/// the quote test against the real payload.
int _propertyUnits(
  NotionWriteContent content,
  List<NotionWriteTarget> targets,
) {
  var units = 0;
  for (final target in targets) {
    units += switch (target.field) {
      'title' => content.title.trim().length,
      'slug' => content.slug?.length ?? 0,
      'summary' => content.summary?.length ?? 0,
      'author' => content.authorName?.length ?? 0,
      // Tags join into one text item when the column is a text column, and cost
      // nothing as words when it is a selecting one.
      'tags' =>
        target.type == 'rich_text'
            ? content.tags.join(notionTextTagSeparator).length
            : 0,
      'date' => 0,
      _ => 0,
    };
  }
  return units;
}

/// The characters the body's blocks carry.
///
/// Walks the same rich-text arrays [notionBlockChildren] produced, counting what
/// the ceiling is applied to.
int _bodyUnits(NotionBlocksWrite? body) {
  if (body == null) return 0;
  var units = 0;
  for (final child in body.children) {
    final inner = child[child['type']];
    if (inner is! Map) continue;
    final items = inner['rich_text'];
    if (items is! List) continue;
    for (final item in items) {
      if (item is! Map) continue;
      final text = item['text'];
      if (text is! Map) continue;
      final content = text['content'];
      if (content is String) units += content.length;
    }
  }
  return units;
}

NotionAccountWhy _whyOfReason(
  NotionWriteBlockReason reason,
) => switch (reason) {
  NotionWriteBlockReason.columnAbsent => NotionAccountWhy.columnAbsent,
  NotionWriteBlockReason.columnReadOnly => NotionAccountWhy.columnReadOnly,
  NotionWriteBlockReason.columnWrongType => NotionAccountWhy.columnWrongType,
  NotionWriteBlockReason.optionMissing => NotionAccountWhy.optionMissing,
  NotionWriteBlockReason.optionsNeverRead => NotionAccountWhy.optionsNeverRead,
  NotionWriteBlockReason.needsIdentity => NotionAccountWhy.needsIdentity,
  NotionWriteBlockReason.wouldOverwriteTitle =>
    NotionAccountWhy.wouldOverwriteTitle,
};

NotionAccountWhy _whyOfLoss(NotionBlockLossKind kind) => switch (kind) {
  NotionBlockLossKind.headingLevelClamped =>
    NotionAccountWhy.headingLevelClamped,
  NotionBlockLossKind.attributionNotWritten =>
    NotionAccountWhy.attributionNotWritten,
  NotionBlockLossKind.imageAltNotWritten => NotionAccountWhy.imageAltNotWritten,
  NotionBlockLossKind.imageUrlNotAbsolute =>
    NotionAccountWhy.imageUrlNotAbsolute,
};

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
