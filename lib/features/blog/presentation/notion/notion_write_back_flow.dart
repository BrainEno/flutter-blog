/// Reaching a write-back from an article the reader is looking at.
///
/// This is the slice's actual work. The tenth slice built a sender that walks a
/// request list and a screen that quotes it; neither could be *reached*, because the
/// thing a real article page has and a preview does not is the answer to "which row
/// is this". Three states, and they are the reason one entry point cannot get away
/// with three guesses:
///
/// 1. **A page opened from the workspace this app is reading.** `blog.id` is Notion's
///    page id there - the read path keys its articles by the page object's own `id` -
///    so the page names itself, and [prepare] takes it.
/// 2. **A copy on this device.** The row is a `local:` device row, and the only thing
///    that connects it to a page is its provenance record: the origin ref, the
///    workspace it came from, and what that page had said when it was taken (ADR
///    0014). The page id comes out of that record and nowhere else, and [prepareCopy]
///    takes it.
/// 3. **Anything else** - an article of the no-wave backend, a device row the device
///    wrote itself, a copy of a workspace this build is not reading. There is no page
///    to write to. That is said, with its reason, and no request is made.
///
/// The rule all three obey: **an id is Notion's page id or the write does not happen.**
/// `ArticleRef.id` is "the public slug for a remote source, the device id for the local
/// library" and `ArticleRef.serverId` is the no-wave backend's work id - none of those
/// name a row in a workspace, and `PATCH /v1/pages/{id}` refuses a stranger only
/// *after* the author has pressed confirm. A slug that happens to look like a uuid is
/// the dangerous case, which is why state 3 decides on the article's own **source** and
/// never on the shape of the string.
///
/// Two things a page cannot answer for itself are read before the screen opens: the
/// table's live columns, and the page's own parent and last-edited stamp. The first is
/// what makes the price on the screen the price of *now*; the second is what lets the
/// screen say "this page has been edited in Notion since you copied it", which the app
/// holds as data ([ArticleProvenance.originUpdatedAt] against `last_edited_time`)
/// rather than as a hope.
///
/// Not in this slice: **the body.** Assembling the block list needs
/// `notionBlockChildren`, which lives in the data layer, and the agreement's request
/// list has to be computed from that same mapping (a count the screen shows and the
/// sender does not share may not diverge). So the ask this flow builds carries no
/// blocks, the screen says the body stays as it is, and the day a write-back sends
/// prose is the day the agreement gets built behind a domain port in the data layer.
/// A presentation file importing a data file would have "worked", and would have undone
/// the one rule that keeps the mapping reviewable.
library;

import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/content_source_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/notion/notion_client.dart';
import 'package:belog/core/notion/notion_source_settings.dart';
import 'package:belog/core/utils/app_logger.dart';
import 'package:belog/core/utils/show_snackbar.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_property_mapping.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/domain/repositories/notion_article_writer.dart';
import 'package:belog/features/blog/domain/repositories/notion_block_mapper.dart';
import 'package:belog/features/blog/presentation/notion/notion_write_back_sheet.dart';
import 'package:belog/features/blog/presentation/notion/write_back_words.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/router/route_paths.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

/// What the entry point found out about the article on screen.
sealed class NotionWriteBackStart {
  const NotionWriteBackStart();
}

/// The agreement is built; the screen has a price to show.
final class NotionWriteBackReady extends NotionWriteBackStart {
  const NotionWriteBackReady(this.ask);
  final NotionWriteAsk ask;
}

/// Nothing was sent, and [block] says why.
final class NotionWriteBackBlocked extends NotionWriteBackStart {
  const NotionWriteBackBlocked(this.block, {this.failure});

  final NotionWriteBackRefusal block;

  /// The failure behind the block, when there is one worth reading: an unreadable
  /// table is Notion's answer, not this app's, and it is the author's to see.
  final Failure? failure;
}

/// Finds the row an article on screen belongs to, and the agreement for it.
class NotionWriteBackFlow {
  NotionWriteBackFlow({
    required NotionSourceSettings settings,
    required ArticleProvenanceStore provenance,
    required this.writer,
    required NotionClient client,
    required NotionBlockMapper blockMapper,
    Future<NotionPropertySchema> Function(String dataSourceId)? schema,
  }) : _settings = settings,
       _provenance = provenance,
       _client = client,
       _blockMapper = blockMapper,
       _schema = schema;

  final NotionSourceSettings _settings;
  final ArticleProvenanceStore _provenance;

  /// The sender the screen runs. Public because the sheet needs it and this flow is the
  /// only thing that knows which scope's writer is the right one - a second owner of a
  /// Notion client would be a second place for a token to outlive the workspace.
  final NotionArticleWriter writer;

  final NotionClient _client;

  /// The body mapping, reached through its port.
  ///
  /// This is what lets an agreement count body chunks at all: the request list shown
  /// on screen and the payload the sender builds have to come from one mapping, and
  /// that mapping lives below the layer line (`notionBlockChildren` reads Notion's
  /// block vocabulary). Calling the port is the only way a presentation file may learn
  /// how many requests a paragraph list costs.
  final NotionBlockMapper _blockMapper;

  /// Overridable so a test can hand this flow a table without a token. Null reads the
  /// live schema through the same client the write will use.
  final Future<NotionPropertySchema> Function(String dataSourceId)? _schema;

  /// The agreement for a page the app read straight out of a workspace.
  ///
  /// [blog] must have come from the Notion source - the reader's own article does, and
  /// no-wave's does not - because `blog.id` is read as a page id here and that is only
  /// true for an article the Notion read path produced.
  Future<NotionWriteBackStart> prepare(Blog blog) async {
    final tableId = await _tableId();
    if (tableId == null) {
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.tableUnknown);
    }
    if (blog.source != ContentSourceId.notion) {
      // A no-wave article: its `id` is the public slug and its `serverId` the
      // backend's work id. Neither is a page id, whatever shape either string has, and
      // writing one would address a row this app has never seen.
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.originNotNotion,
      );
    }
    return _assemble(
      // Not `NotionWriteContent.fromBlog`: that one feeds `Blog.updatedAt` into the
      // date slot, and for an article read out of a workspace that field is *either*
      // the date column's value *or* the page's `last_edited_time` - the mapper picks
      // the second whenever the first is absent, and the article carries no note about
      // which it got. Writing an edit stamp back into a publication date would invent
      // an authored date the workspace never had, so the slot is left empty here and
      // `_assemble` reports the skipped column.
      content: NotionWriteContent(
        title: blog.title,
        tags: blog.tags,
        authorName: blog.posterName,
      ),
      pageId: blog.id,
      tableId: tableId,
      // A page read out of the workspace: the app holds Markdown it re-blocked for
      // reading, so writing it back would replace paragraphs nobody edited.
      bodyOmission: NotionWriteBodyOmission.notAsked,
    );
  }

  /// The agreement for a device row, whichever kind of write it is.
  ///
  /// The one place that decides between writing back and creating, and it decides from the
  /// provenance record alone - never from the shape of an id, never from what the table
  /// looked like last time. That single question is what makes the two writes safe against
  /// each other: an article with a record goes to that page, and an article without one is
  /// this app's own, so the only write that can describe it is a new row.
  ///
  /// Once a create lands, the record exists, and this method answers differently on the next
  /// press. That is the whole reason the flow records provenance itself rather than leaving
  /// it to the caller: a publish that a second press repeats is a duplicate row.
  Future<NotionWriteBackStart> prepareSaved(LocalArticle article) async {
    final record = await _provenance.copyRecordOfLocalArticle(article.id);
    if (record == null) return prepareCreate(article);
    return prepareCopy(article, knownRecord: record);
  }

  /// The agreement for **a new row** of the configured table, holding this device article.
  Future<NotionWriteBackStart> prepareCreate(LocalArticle article) async {
    final tableId = await _tableId();
    if (tableId == null) {
      // Not "there is no page" - the reader's own configuration has no table to put a row
      // in, which is the source page's problem to fix.
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.tableUnknown);
    }
    final blocks = parseArticleMarkdown(article.body);
    return _assemble(
      content: NotionWriteContent(
        title: article.title,
        tags: article.tags,
        summary: article.summary.isEmpty ? null : article.summary,
      ),
      pageId: '',
      tableId: tableId,
      localArticleId: article.id,
      localRevision: article.revision,
      blocks: blocks,
      // A row that does not exist yet has no body to collide with, so the append is
      // unambiguous: no omission, and no probe of a page that has no children.
      creating: true,
    );
  }

  /// The agreement for a copy the author edited on this device.
  ///
  /// [knownRecord] is the provenance row `prepareSaved` already read. Passing it avoids a
  /// second read of the same row - and the record is not optional in practice: without one
  /// there is no page this text belongs to, which is a refusal the reader has to be shown
  /// rather than a create in disguise.
  Future<NotionWriteBackStart> prepareCopy(
    LocalArticle article, {
    ArticleProvenance? knownRecord,
  }) async {
    final tableId = await _tableId();
    if (tableId == null) {
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.tableUnknown);
    }
    final record =
        knownRecord ?? await _provenance.copyRecordOfLocalArticle(article.id);
    if (record == null) {
      // A device row with no record: this app wrote it. There is no page it came from,
      // and inventing one is the failure ADR 0014 exists to prevent.
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.localNotCopy);
    }
    if (record.origin.source != ContentSourceId.notion) {
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.originNotNotion,
      );
    }
    if (record.originNamespace !=
        ContentSourceTarget.notion(tableId).namespace) {
      // Two workspaces share one API origin, so the namespace is the only thing that
      // tells them apart: this copy came from a table the app is not reading, and the
      // column names in hand are that other table's (ADR 0013).
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.otherWorkspace,
      );
    }
    // The body: what the author has in the editor right now, as blocks. Whether it
    // may go is a second question, answered below by what the page already holds.
    final blocks = parseArticleMarkdown(article.body);
    final existing = blocks.isEmpty
        ? null
        : await _existingBodyBlocks(record.origin.id);
    final bodyOmission = blocks.isEmpty
        ? NotionWriteBodyOmission.notAsked
        : existing == null
        ? NotionWriteBodyOmission.unknown
        : existing > 0
        ? NotionWriteBodyOmission.pageHasBody
        : null;
    return _assemble(
      // The author's own fields. `summary` is offered here and not for a page read
      // from the workspace, because `LocalArticle.summary` is words the author typed
      // while `Blog.summary` may be a lede this app cut from the opening - and a cut
      // one sent back would make the app the source of words nobody chose.
      // No `date`. `LocalArticle.updatedAt` is stamped with the device clock by every
      // writer the row has - the editor on each save (`local_editor_cubit.dart`), the
      // copier at the moment of copying, the import codec - so it is "when this device
      // last wrote the row", not a date the author ever entered. Putting it in a
      // workspace's publication-date column would publish the app's own clock as an
      // authored fact, and nothing in the table could later tell the two apart.
      content: NotionWriteContent(
        title: article.title,
        tags: article.tags,
        summary: article.summary.isEmpty ? null : article.summary,
      ),
      pageId: record.origin.id,
      tableId: tableId,
      record: record,
      localRevision: article.revision,
      blocks: bodyOmission == null ? blocks : const [],
      bodyOmission: bodyOmission,
      existingBodyBlocks: existing,
    );
  }

  /// The rest of the work, once a page id and a table are in hand.
  ///
  /// Two reads, and both are the reason the write is safe rather than two extra chances
  /// to fail: one says what the page's parent and stamp are now, the other what the
  /// table's columns are now.
  Future<NotionWriteBackStart> _assemble({
    required NotionWriteContent content,
    required String pageId,
    required String tableId,
    ArticleProvenance? record,
    String? localArticleId,
    int? localRevision,
    List<ArticleBlock> blocks = const [],
    NotionWriteBodyOmission? bodyOmission,
    int? existingBodyBlocks,
    bool creating = false,
  }) async {
    final Map<String, dynamic>? page;
    final NotionPropertySchema schema;
    try {
      // A create has no page to read: the row is what the write produces. Skipping the read
      // is not an optimisation - `readPage('')` would answer 400 and the flow would report a
      // pre-flight failure about a page nobody asked for.
      page = creating ? null : await _client.readPage(pageId: pageId);
      schema =
          await (_schema?.call(tableId) ??
              _client.readPropertyColumns(dataSourceId: tableId));
    } on Object catch (error) {
      return NotionWriteBackBlocked(
        NotionWriteBackRefusal.remoteUnreadable,
        failure: Failure(
          creating ? '新建一行之前读不到那张表的列。' : '写回之前读不到那一页或那张表。',
          kind: FailureKind.network,
          code: 'notion.write_back.preflight',
          cause: error,
        ),
      );
    }
    if (page == null) {
      return _assembleFromSchema(
        content: content,
        pageId: pageId,
        tableId: tableId,
        record: record,
        localArticleId: localArticleId,
        localRevision: localRevision,
        blocks: blocks,
        bodyOmission: bodyOmission,
        existingBodyBlocks: existingBodyBlocks,
        schema: schema,
        creating: true,
      );
    }
    final remoteParentId = _parentTableOf(page);
    if (remoteParentId == null) {
      // No parent, an unreadable parent shape, or a page that is not a table row. The
      // pre-flight read succeeded, so this is not a connectivity answer - it is the
      // workspace declining to say which table the page belongs to.
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.parentUnknown);
    }
    if (remoteParentId != tableId) {
      // The page has moved out from under the configured table, so the plan below
      // would be built from another table's column names. Notion refuses those -
      // possibly after a first request landed, which is the part worth spending a
      // request to avoid.
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.pageInAnotherTable,
      );
    }
    return _assembleFromSchema(
      content: content,
      pageId: pageId,
      tableId: tableId,
      record: record,
      localArticleId: localArticleId,
      localRevision: localRevision,
      blocks: blocks,
      bodyOmission: bodyOmission,
      existingBodyBlocks: existingBodyBlocks,
      schema: schema,
      remoteParentId: remoteParentId,
      remoteEditedAt: _lastEditedOf(page),
    );
  }

  /// The plan, the price and the agreement - once the table's columns are known.
  ///
  /// Shared by the two writes because everything here is the same for them: the map, the
  /// plan, the account's numbers and the ask's fields. What differs is only how the columns
  /// were reached (read from a page's table, or read straight off the configured one) and
  /// whether a page id exists yet, and both are already arguments.
  Future<NotionWriteBackStart> _assembleFromSchema({
    required NotionWriteContent content,
    required String pageId,
    required String tableId,
    required NotionPropertySchema schema,
    ArticleProvenance? record,
    String? localArticleId,
    int? localRevision,
    List<ArticleBlock> blocks = const [],
    NotionWriteBodyOmission? bodyOmission,
    int? existingBodyBlocks,
    String? remoteParentId,
    DateTime? remoteEditedAt,
    bool creating = false,
  }) async {
    final properties = await _propertyMap();
    final plan = planNotionArticleWrite(
      content: content,
      columnTypes: schema.types,
      columnOptions: schema.optionWords,
      map: properties,
    );
    // The date column is reported as skipped only when it is really there and really
    // writable: an app that announced "your date was left out" about a table with no
    // date column would be describing a problem the reader cannot find.
    final dateName = properties.nameFor('date');
    final dateColumnSkipped =
        dateName != null && schema.types[dateName] == 'date';
    // One mapping, used for the price the author is shown. The sender maps the same
    // blocks again when it builds the payload; `notionBlockChildren` is pure, so the
    // two answers are the same list - and the alternative (carrying Notion's JSON
    // through the domain) is the thing ADR 0016 refuses.
    final mapped = blocks.isEmpty
        ? null
        : _blockMapper.map(blocks: blocks, webBaseUrl: null);
    final account = NotionWriteAccount.from(
      content: content,
      plan: plan,
      blocks: blocks,
      body: mapped,
      intent: creating ? NotionWriteIntent.create : NotionWriteIntent.update,
    );
    final ask = NotionWriteAsk(
      content: content,
      plan: plan,
      account: account,
      pageId: pageId,
      tableId: tableId,
      // A create has no record to read the row out of, and it is the write that most needs
      // the id: the article's whole point is that it is *this* device row's copy of a page
      // that did not exist a moment ago.
      localArticleId: localArticleId ?? record?.localArticleId,
      localRevision: localRevision,
      originRecord: record,
      blocks: blocks,
      bodyOmission: bodyOmission,
      existingBodyBlocks: existingBodyBlocks,
      remoteEditedAt: remoteEditedAt,
      remoteParentId: remoteParentId,
      dateColumnSkipped: dateColumnSkipped,
    );
    if (!ask.canWrite) {
      // Named separately because the two answers send the author to different places: a
      // table whose columns refuse every slot of this article is a mapping problem, and a
      // table with no title column at all is a schema problem that no mapping fixes.
      if (creating && !ask.canNameNewRow) {
        return const NotionWriteBackBlocked(
          NotionWriteBackRefusal.createNeedsTitle,
        );
      }
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.nothingToWrite,
      );
    }
    return NotionWriteBackReady(ask);
  }

  /// How many body blocks the page already holds, or null when that could not be read.
  ///
  /// One page of children answers the only question asked here - *any* - so a page with
  /// a cursor still outstanding counts as one block rather than as zero: `hasMore`
  /// beside an empty first page is Notion saying there is more than it showed, and the
  /// conservative answer is the one that cannot put the author's article in twice.
  ///
  /// The read is worth a request: `PATCH /v1/blocks/{id}/children` **appends**. This app
  /// has no delete verb, so a body written onto a page that already has paragraphs is a
  /// page holding the article twice, and the only way out left to a reader is to open
  /// Notion and delete one copy by hand - block by block.
  Future<int?> _existingBodyBlocks(String pageId) async {
    try {
      final page = await _client.readBlockChildren(blockId: pageId);
      return page.blocks.isEmpty ? (page.hasMore ? 1 : 0) : page.blocks.length;
    } on Object {
      return null;
    }
  }

  /// Remembers that the device row [ask] describes is now a copy of the page [pageId].
  ///
  /// The create's other half, and the reason this flow - not the screen - does it. A row
  /// that was made and not recorded is a row the app will make again: the next press finds no
  /// provenance, so `prepareSaved` chooses create a second time and the author's table holds
  /// two copies of one article. Recording it is the only thing that turns a publish into a
  /// write that can be repeated safely, so it happens as soon as an event names the row,
  /// including the ones that arrive *before* the write stops on its body.
  ///
  /// The stamp is read back rather than assumed. `originUpdatedAt` is what a later refresh
  /// compares against, and a stamp invented here would be a claim about Notion's clock this
  /// app cannot support - so one request buys the same fact the copy path gets for free. If
  /// that read fails, the write itself is the newest evidence about the row, and `now` is
  /// recorded with this comment as its warrant.
  Future<void> rememberCreatedRow(NotionWriteAsk ask, String pageId) async {
    final localArticleId = ask.localArticleId;
    if (localArticleId == null || pageId.isEmpty) return;
    final now = DateTime.now().toUtc();
    DateTime originUpdatedAt = now;
    try {
      originUpdatedAt =
          _lastEditedOf(await _client.readPage(pageId: pageId)) ?? now;
    } on Object {
      // Deliberately swallowed: the row is already in the table and the record has to be
      // written whatever the stamp turns out to be. A provenance row missing by a hair's
      // breadth is the failure that duplicates the article.
    }
    await _provenance.record(
      ArticleProvenance(
        localArticleId: localArticleId,
        origin: const ArticleRef(source: ContentSourceId.notion, id: pageId),
        originNamespace: ContentSourceTarget.notion(ask.tableId).namespace,
        originTitle: ask.content.title,
        copiedAt: now,
        originUpdatedAt: originUpdatedAt,
        localRevision: ask.localRevision ?? 0,
      ),
    );
  }

  /// The table this device points at, or null when it points at none.
  Future<String?> _tableId() async {
    final raw = (await _settings.readDataSourceId())?.trim();
    return raw == null || raw.isEmpty ? null : raw;
  }

  /// The column names this device was told about.
  ///
  /// An unreadable map is the default map rather than a crash, exactly as the source's
  /// scope reads it (`notion_scope.dart`): the defaults are the names Notion's own
  /// template uses, and the plan will refuse any column that does not match them.
  Future<NotionPropertyMap> _propertyMap() async {
    try {
      return notionPropertyMapFromFields(await _settings.readPropertyMap());
    } on Object {
      return const NotionPropertyMap();
    }
  }

  static DateTime? _lastEditedOf(Map<String, dynamic> page) {
    final raw = page['last_edited_time'];
    return raw is String ? DateTime.tryParse(raw)?.toUtc() : null;
  }

  /// The table a page belongs to, from the page's own parent.
  ///
  /// Null means **this app does not know where the page lives**, and the caller treats
  /// that as a refusal: a write addresses the page through one table's column names, and
  /// guessing from silence is how a property map reaches a page in another table.
  ///
  /// The `type` field decides, not the presence of an id key. Notion answers
  /// `data_source_id` for a row of a data source and `database_id` for one of a legacy
  /// database - both are supported because a workspace that has not migrated shows the
  /// second while this app's reading path follows the first. A `workspace` or
  /// `block_id` parent is a page that is not a row of any table at all, and an unknown
  /// `type` (or a known one whose id is missing or empty) is a shape this file has not
  /// been taught to read. Neither is allowed to look like permission to write.
  static String? _parentTableOf(Map<String, dynamic> page) {
    final parent = page['parent'];
    if (parent is! Map) return null;
    final type = parent['type'];
    if (type != 'data_source_id' && type != 'database_id') return null;
    final value = parent[type];
    if (value is! String) return null;
    final id = value.trim();
    return id.isEmpty ? null : id;
  }
}

/// Opens the confirmation screen for a Notion page the reader is looking at.
///
/// Returns what the flow found, so a caller - a test, or a screen that wants to
/// refresh after a write - can act on it. A blocked write-back is said in a snack bar
/// instead of opening a sheet: an author with nothing to write back does not need a
/// screen of numbers to read first.
Future<NotionWriteBackStart?> openNotionWriteBack(
  BuildContext context,
  Blog blog, {
  NotionWriteBackFlow? flow,
}) async {
  final started = flow ?? _flowFromContainer();
  if (started == null) {
    showSnackBar(context, context.l10n.notionWriteBackUnavailable);
    return const NotionWriteBackBlocked(NotionWriteBackRefusal.sourceNotActive);
  }
  final prepared = await started.prepare(blog);
  if (!context.mounted) return prepared;
  return _open(context, started, prepared, started.writer);
}

/// Opens the confirmation screen for a row the author was editing on this device.
///
/// The local editor's entry point, and the reason [NotionWriteBackFlow.prepareSaved]
/// exists: the row on screen is a device row, so the page it belongs to is only ever
/// known from its provenance record, and the text to send is the text that is
/// **saved** - the caller flushes first, because an agreement built from unsaved
/// editor contents is a quote for words the device does not hold yet.
///
/// Named for what the caller holds rather than for the write that happens, because that
/// write is not the caller's decision: a row whose record names a page is updated, and a
/// row this app wrote itself is created. Two buttons would have put the choice that decides
/// whether the author's table gains a row in the widget that knows least about it. This was
/// `openNotionWriteBackForCopy` until the thirteenth slice made a create possible, and the
/// old name is gone rather than aliased: nothing reads it, and a name that promises an
/// answer the function no longer gives is the kind of alias that outlives its excuse.
Future<NotionWriteBackStart?> openNotionWriteBackForLocalArticle(
  BuildContext context,
  LocalArticle article, {
  NotionWriteBackFlow? flow,
}) async {
  final started = flow ?? _flowFromContainer();
  if (started == null) {
    showSnackBar(context, context.l10n.notionWriteBackUnavailable);
    return const NotionWriteBackBlocked(NotionWriteBackRefusal.sourceNotActive);
  }
  // Prepared before the screen is opened, and the context is re-checked after: the read
  // of the page's blocks and its parent is a round trip, and an author who left the
  // editor while it was in flight must not have a sheet pushed onto a dead route.
  final prepared = await started.prepareSaved(article);
  if (!context.mounted) return prepared;
  return _open(context, started, prepared, started.writer);
}

/// The sheet for an agreement this app already built.
///
/// Split from [openNotionWriteBack] because a copy's entry point lives on a different
/// screen with different dependencies: the local editor holds the row and its revision,
/// and the reader holds an article and a source. What they share is the ask, which is
/// the whole reason the agreement is an object.
Future<NotionWriteBackStart?> _open(
  BuildContext context,
  NotionWriteBackFlow flow,
  NotionWriteBackStart start,
  NotionArticleWriter writer,
) async {
  // Every write goes through the recorder, not only a create: the recorder decides from the
  // agreement it is handed, and an ask that turns out to be an update passes straight through.
  // Wiring this at the screen would have left the record depending on a sheet that the author
  // is allowed to close mid-write.
  writer = _ProvenanceRecordingWriter(writer, flow);
  if (start case NotionWriteBackBlocked blocked) {
    showSnackBar(
      context,
      notionWriteBackRefusalSentence(
        context.l10n,
        blocked.block,
        failure: blocked.failure,
      ),
    );
    return start;
  }
  final ask = (start as NotionWriteBackReady).ask;
  if (!context.mounted) return start;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => NotionWriteBackSheet(
      writer: writer,
      ask: ask,
      // The one way a quoted price can still be changed: edit the copy, and the next
      // time this screen opens, the account is built over what the author left there.
      // Only offered when there *is* a device row to open - a page read straight from
      // the workspace has no local copy, and a button onto an empty editor would be an
      // invention.
      onEditLocally: ask.localArticleId == null
          ? null
          : () {
              Navigator.of(sheetContext).pop();
              context.go(RoutePaths.localArticle(ask.localArticleId!));
            },
      // Re-reading the page is the honest next step after a stop whose batch may have
      // landed anyway. The reader does that by re-opening the article, which is what
      // closing this sheet lets them do.
      onRebrowse: () => Navigator.of(sheetContext).pop(),
    ),
  );
  return start;
}

/// The sender with the create's bookkeeping bolted on.
///
/// One job: when a write's stream reports a row it made, that row is recorded as this
/// device's copy before the event is passed on. It sits between the screen and the sender
/// rather than inside either because the two are both unreliable witnesses - the sheet can
/// be closed while the requests keep going, and the sender has no business touching the
/// device database - and the record is the one fact that has to survive both.
final class _ProvenanceRecordingWriter implements NotionArticleWriter {
  const _ProvenanceRecordingWriter(this._inner, this._flow);

  final NotionArticleWriter _inner;
  final NotionWriteBackFlow _flow;

  @override
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask) => _inner.write(ask);

  @override
  Stream<NotionWriteBackResult> create(NotionWriteAsk ask) =>
      _recording(_inner.create(ask), ask);

  /// The same stream, with the record written the first time an event names a row.
  ///
  /// Written on the first sighting rather than at the end, because a create that stops on its
  /// body has still created the row: waiting for a clean finish would forget exactly the
  /// writes whose authors are most likely to press the button again.
  Stream<NotionWriteBackResult> _recording(
    Stream<NotionWriteBackResult> results,
    NotionWriteAsk ask,
  ) async* {
    var remembered = false;
    await for (final result in results) {
      final created = switch (result) {
        NotionWriteBackProgress(:final receipt) => receipt.createdPageId,
        NotionWriteBackDone(:final receipt) => receipt.createdPageId,
        NotionWriteBackStopped(:final receipt) => receipt.createdPageId,
        NotionWriteBackRefused() => null,
      };
      if (created != null && created.isNotEmpty && !remembered) {
        remembered = true;
        try {
          await _flow.rememberCreatedRow(ask, created);
        } on Object catch (error) {
          // The row exists in the workspace and the device could not be told about it. This
          // app cannot undo the create, so what is left is to say it out loud: the sheet's
          // own line about the row it made is built from the receipt, not from this record,
          // so the author still learns not to send again - and the warning is the record
          // this build left behind for whoever reads the logs.
          AppLogger.error(
            'Notion created row $created, and its provenance record failed to '
            'write: the next publish will make a second copy.',
            error: error,
          );
        }
      }
      yield result;
    }
  }
}

/// The flow for the source this app is reading now, or null when there is none.
///
/// Resolved from the container because that is where the Notion scope already keeps the
/// client, the credential and the sender: while a workspace is active all three are
/// registered, and when one is not, the write-back is simply unavailable. Nothing here
/// builds a second transport, which is the one way a token could outlive the source it
/// belongs to.
NotionWriteBackFlow? _flowFromContainer() {
  final locator = GetIt.instance;
  if (!locator.isRegistered<NotionArticleWriter>() ||
      !locator.isRegistered<NotionBlockMapper>() ||
      !locator.isRegistered<NotionClient>() ||
      !locator.isRegistered<NotionSourceSettings>() ||
      !locator.isRegistered<ArticleProvenanceStore>()) {
    return null;
  }
  final source = activeContentSource();
  if (source == null || source.id != ContentSourceId.notion) return null;
  return NotionWriteBackFlow(
    settings: locator<NotionSourceSettings>(),
    provenance: locator<ArticleProvenanceStore>(),
    writer: locator<NotionArticleWriter>(),
    client: locator<NotionClient>(),
    blockMapper: locator<NotionBlockMapper>(),
  );
}
