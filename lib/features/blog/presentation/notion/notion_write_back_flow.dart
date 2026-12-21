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
import 'package:belog/features/local_library/domain/local_article_repository.dart';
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
    required NotionArticleWriter writer,
    required NotionClient client,
    required NotionBlockMapper blockMapper,
    Future<NotionPropertySchema> Function(String dataSourceId)? schema,
    Future<LocalArticle?> Function(String localArticleId)? currentArticle,
  }) : _settings = settings,
       _provenance = provenance,
       _sender = writer,
       _client = client,
       _blockMapper = blockMapper,
       _schema = schema,
       _currentArticle = currentArticle;

  final NotionSourceSettings _settings;
  final ArticleProvenanceStore _provenance;

  /// The sender this flow was handed, before the flow's own bookkeeping.
  final NotionArticleWriter _sender;

  /// The sender the screen runs: [_sender] with this slice's two guarantees bolted on.
  ///
  /// Public because the sheet needs a writer and this flow is the only thing that knows which
  /// scope's sender is the right one - a second owner of a Notion client would be a second
  /// place for a token to outlive the workspace.
  ///
  /// Exposed **guarded** rather than raw on purpose. The revision check and the created-row
  /// record belong to the write, not to the screen that happens to be open: they were wired in
  /// `_open`, which meant a caller that drove `flow.writer` directly - a test, or any future
  /// entry point that is not the bottom sheet - silently skipped both. A guarantee that only
  /// holds when one particular widget is on screen is not a guarantee.
  late final NotionArticleWriter writer = _ProvenanceRecordingWriter(
    _sender,
    this,
  );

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

  /// The device's **current** row for an article id, when this build can reach the local
  /// library at all.
  ///
  /// One question and one use: is the article the screen is quoting still the row on disk?
  /// An ask is built from a `LocalArticle` the caller handed in, and between that moment and
  /// the author pressing confirm the editor may save again. Without this read the app sends
  /// what it re-read, shows what it remembered, and the author approves a document that is
  /// not the one that goes out.
  ///
  /// Null means the check cannot be asked at all. It is null for a page opened straight from
  /// the workspace (no device row, nothing to compare) and for a flow assembled without the
  /// local library; the second case is logged, because silently skipping a consistency check is
  /// how a guarantee becomes a comment: see [stalenessOf].
  final Future<LocalArticle?> Function(String localArticleId)? _currentArticle;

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
    if (record == null) {
      // No record. That is either "this app never made a row" or "this app made one and
      // could not write it down", and the two differ in whether the next POST is a publish
      // or a duplicate - which is the only thing in this file worth getting wrong loudly.
      // The pending queue is what tells them apart, so it is asked before create is chosen.
      final pending = await _settings.readPendingCreatedRow(article.id);
      if (pending != null) {
        final adopted = await _adoptPendingRow(article, pending);
        if (adopted == null) {
          return const NotionWriteBackBlocked(
            NotionWriteBackRefusal.rowAwaitsAdoption,
          );
        }
        return prepareCopy(article, knownRecord: adopted);
      }
      return prepareCreate(article);
    }
    return prepareCopy(article, knownRecord: record);
  }

  /// Files a row Notion already has as this device row's origin, and returns the record.
  ///
  /// The recovery half of a create whose record failed: the page id survived in the pending
  /// queue, so the app can point the article at the row it made **instead of making another
  /// one**. Returning null rather than throwing is the contract - the caller has to be able to
  /// say "I know a row of yours is out there and I cannot yet attach it", which is a sentence,
  /// not an exception.
  ///
  /// The queue entry is only cleared once the record is on disk: an adopt that half-succeeds
  /// must stay retriable, since the cost of retrying it is one write to SQLite and the cost of
  /// losing it is a duplicate article.
  Future<ArticleProvenance?> _adoptPendingRow(
    LocalArticle article,
    NotionPendingCreatedRow pending,
  ) async {
    final tableId = await _tableId();
    if (tableId == null) return null;
    if (pending.tableId.isNotEmpty && pending.tableId != tableId) {
      // The row was made against a table this app no longer reads. Attaching it would hand a
      // write to a page whose columns are the configured table's names, so the queue stays put
      // and the author is told, rather than the app guessing which table owns the row.
      return null;
    }
    final now = DateTime.now().toUtc();
    DateTime originUpdatedAt = now;
    try {
      originUpdatedAt =
          _lastEditedOf(await _client.readPage(pageId: pending.pageId)) ?? now;
    } on Object {
      // Same warrant as [rememberCreatedRow]: the create itself is the evidence, and a stamp
      // this app cannot read is worth less than a record that lets the article find its row.
    }
    final provenance = ArticleProvenance(
      localArticleId: article.id,
      origin: ArticleRef(source: ContentSourceId.notion, id: pending.pageId),
      originNamespace: ContentSourceTarget.notion(tableId).namespace,
      originTitle: article.title,
      copiedAt: now,
      originUpdatedAt: originUpdatedAt,
      localRevision: article.revision,
    );
    try {
      await _provenance.record(provenance);
      await _settings.clearPendingCreatedRow(article.id);
    } on Object catch (error) {
      AppLogger.error(
        'Notion row ${pending.pageId} could not be adopted as the origin of '
        'this article: the queue entry stays, so the next look retries it.',
        error: error,
      );
      return null;
    }
    return provenance;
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
      // The same date rule as [prepareCopy], and it matters more here: a create is
      // the row's first day in the table, so whatever this call leaves out of the
      // date column is a hole an author has to notice and fill by hand later. A null
      // `authoredAt` still writes nothing - an empty column is a fact, the device
      // clock in it is a forgery.
      content: NotionWriteContent(
        title: article.title,
        tags: article.tags,
        summary: article.summary.isEmpty ? null : article.summary,
        date: article.authoredAt,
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
      // The authored date, and never the save stamp. `LocalArticle.updatedAt` is
      // written with the device clock by every writer the row has - the editor on each
      // save (`local_editor_cubit.dart`), the copier at the moment of copying, the
      // import codec - so it answers "when did this device last touch the row", not
      // "when did the author write this", and a table cannot tell the two apart after
      // the fact. `authoredAt` (schema v26) is the column that means the second thing,
      // and it is null when nobody recorded one - which the sheet then says out loud
      // rather than letting the date column quietly keep an old value.
      //
      // `authoredAt` also covers a date an *import* inferred from the file's own clock.
      // That is deliberate: the Markdown sheet counted those rows separately before the
      // author accepted the batch, so the date is one they were shown and took, not one
      // this app invented at send time.
      content: NotionWriteContent(
        title: article.title,
        tags: article.tags,
        summary: article.summary.isEmpty ? null : article.summary,
        date: article.authoredAt,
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
    // The date column is reported as skipped only when it is really there, really
    // writable, **and this article has no authored date to put in it**: an app that
    // announced "your date was left out" about a table with no date column would be
    // describing a problem the reader cannot find, and about a column it did just
    // filled would be taking back a promise the list of targets already made. The
    // field's own doc said all three; the computation had only the first two, which
    // is how a screen ends up denying a write the payload performs.
    final dateName = properties.nameFor('date');
    final dateColumnSkipped =
        !content.carries('date') &&
        dateName != null &&
        schema.types[dateName] == 'date';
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
  /// **The queue is written before the record, never after.** That order is the whole
  /// recovery: a process killed between the two writes leaves a pending entry that
  /// [prepareSaved] adopts on the next look, while the reverse order leaves a created row and
  /// nothing on the device saying so. Writing the queue is the one step allowed to fail the
  /// article's way (a duplicate) rather than the workspace's way (a lost row).
  ///
  /// Idempotent by design. A stream reports the same created row more than once - the progress
  /// event and the terminal one - and an earlier caller already set `remembered`; if it had
  /// not, the record below answers [NotionProvenanceFate.recorded] without rewriting the
  /// copy relation, because re-recording would stamp a fresh `copiedAt` onto a copy that did
  /// not happen again.
  ///
  /// The stamp is read back rather than assumed. `originUpdatedAt` is what a later refresh
  /// compares against, and a stamp invented here would be a claim about Notion's clock this
  /// app cannot support - so one request buys the same fact the copy path gets for free. If
  /// that read fails, the write itself is the newest evidence about the row, and `now` is
  /// recorded with this comment as its warrant.
  Future<NotionProvenanceFate> rememberCreatedRow(
    NotionWriteAsk ask,
    String pageId,
  ) async {
    final localArticleId = ask.localArticleId;
    final row = pageId.trim();
    if (localArticleId == null || row.isEmpty) {
      return NotionProvenanceFate.notApplicable;
    }
    // First: leave a note nobody can lose. A failure here is reported as `lost` below, and
    // it is the one failure this method may not swallow, because without the note the next
    // publish has nothing to adopt.
    await _settings.writePendingCreatedRow(
      NotionPendingCreatedRow(
        localArticleId: localArticleId,
        pageId: row,
        tableId: ask.tableId,
        at: DateTime.now().toUtc(),
      ),
    );
    final existing = await _provenance.copyRecordOfLocalArticle(localArticleId);
    if (existing != null) {
      if (_sameNotionId(existing.origin.id, row) &&
          existing.origin.source == ContentSourceId.notion) {
        await _settings.clearPendingCreatedRow(localArticleId);
        return NotionProvenanceFate.recorded;
      }
      // A record naming a *different* page. Overwriting it would silently orphan the copy
      // relation the author may have built work on, so the app stops and says that two rows
      // are involved instead of choosing one.
      return NotionProvenanceFate.conflicting;
    }
    final now = DateTime.now().toUtc();
    DateTime originUpdatedAt = now;
    try {
      originUpdatedAt =
          _lastEditedOf(await _client.readPage(pageId: row)) ?? now;
    } on Object {
      // Deliberately swallowed: the row is already in the table and the record has to be
      // written whatever the stamp turns out to be. A provenance row missing by a hair's
      // breadth is the failure that duplicates the article.
    }
    await _provenance.record(
      ArticleProvenance(
        localArticleId: localArticleId,
        origin: ArticleRef(source: ContentSourceId.notion, id: row),
        // The namespace the ask was built in, not one re-derived from settings: the same
        // reason `prepareCopy` compares it - two workspaces share one API origin (ADR 0013).
        originNamespace: ContentSourceTarget.notion(ask.tableId).namespace,
        originTitle: ask.content.title,
        copiedAt: now,
        originUpdatedAt: originUpdatedAt,
        localRevision: ask.localRevision ?? 0,
      ),
    );
    await _settings.clearPendingCreatedRow(localArticleId);
    return NotionProvenanceFate.recorded;
  }

  /// Notion's ids arrive both dashed and undashed depending on the endpoint, so "is this the
  /// same row" is a comparison of the digits and nothing else.
  static bool _sameNotionId(String a, String b) {
    String bare(String value) => value.replaceAll('-', '').trim().toLowerCase();
    final left = bare(a);
    return left.isNotEmpty && left == bare(b);
  }

  /// Whether [ask] still describes this device's row, answered at the moment the author
  /// confirms rather than at the moment the quote was built.
  ///
  /// Two things can have moved and they need different sentences: the article's own revision
  /// (the editor saved again while the sheet was open), and the copy relation itself (a record
  /// appeared, vanished, or points at another row - which includes the device row being
  /// deleted outright). The domain already knows how to ask both, in
  /// [NotionWriteAsk.stillAgreesAboutThisPage]; this method only supplies the two current
  /// facts it cannot reach from itself.
  ///
  /// Answering null means "send it", and there are exactly two ways to get there: the write
  /// has no device row behind it at all (a page opened straight from the workspace, where
  /// there is no revision to compare), or the caller is holding a flow that was never given a
  /// way to read the local library. The second is reported by the sender rather than assumed
  /// to agree: a check that cannot run must not read as a check that passed.
  Future<NotionWriteBackRefusal?> stalenessOf(NotionWriteAsk ask) async {
    final localArticleId = ask.localArticleId;
    if (localArticleId == null) return null;
    final read = _currentArticle;
    if (read == null) {
      // No reader, so no comparison. The send goes ahead, and this is the one place the
      // guarantee is weaker than the doc claims - which is why `_flowFromContainer` logs when
      // it happens: the shipped app always has a local library, and a flow built without one is
      // a build that cannot answer the question rather than one that answered "unchanged".
      AppLogger.debug(
        'notion write-back: no local reader, revision check skipped',
      );
      return null;
    }
    final LocalArticle? article;
    try {
      article = await read(localArticleId);
    } on Object {
      // A store that will not answer is not a store that says "unchanged". `deviceUnreadable`
      // rather than `remoteUnreadable`: this is this app's own database failing, and a screen
      // that said "Notion could not be read" would send the author to debug the wrong thing.
      return NotionWriteBackRefusal.deviceUnreadable;
    }
    final record = await _provenance.copyRecordOfLocalArticle(localArticleId);
    if (article == null) {
      // The row is gone (deleted on this device), so there is nothing for this quote to
      // write back to. `copyMoved` says it in the author's words: what they were shown is no
      // longer what the device holds.
      return NotionWriteBackRefusal.copyMoved;
    }
    if (ask.stillAgreesAboutThisPage(
      record: record,
      currentLocalRevision: article.revision,
    )) {
      return null;
    }
    // Which of the two moved decides the sentence, and the two sentences send the author to
    // different places. `articleChanged` means the relation stands and only the *text* moved -
    // the fix is to re-price this draft, which the sheet can do in place. `copyMoved` means the
    // relation this quote was built on is gone - which includes a create whose article has
    // *acquired* a record while the sheet was open: the row now exists, so the verb this
    // agreement carries ("make one") is no longer the truth, and saying "the draft was saved
    // again" would describe a change that did not happen.
    final recordChanged =
        (record?.localArticleId) != (ask.originRecord?.localArticleId) ||
        (record?.origin.id) != (ask.originRecord?.origin.id) ||
        (record?.originNamespace) != (ask.originRecord?.originNamespace);
    return recordChanged
        ? NotionWriteBackRefusal.copyMoved
        : NotionWriteBackRefusal.articleChanged;
  }

  /// A fresh agreement for the same article, at whatever the device holds now.
  ///
  /// What the screen does when [stalenessOf] says the quote expired: the author must not have
  /// to hunt for the button that re-quotes it, and the numbers have to be *rebuilt* rather
  /// than patched - the columns, the request list and the counts all come from the new
  /// revision, and an ask edited in place would carry the old body under new numbers.
  Future<NotionWriteBackStart> requote(NotionWriteAsk ask) async {
    final localArticleId = ask.localArticleId;
    final read = _currentArticle;
    if (localArticleId == null || read == null) {
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.localNotCopy);
    }
    final LocalArticle? article;
    try {
      article = await read(localArticleId);
    } on Object {
      // Same line as [stalenessOf]: a device that cannot read itself cannot re-price either,
      // and this method runs on a screen the author is still holding - an exception escaping
      // here would surface as a widget build error rather than as a sentence.
      return const NotionWriteBackBlocked(
        NotionWriteBackRefusal.deviceUnreadable,
      );
    }
    if (article == null) {
      return const NotionWriteBackBlocked(NotionWriteBackRefusal.copyMoved);
    }
    return prepareSaved(article);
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
  return _open(context, started, prepared);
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
  return _open(context, started, prepared);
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
) async {
  final writer = flow.writer;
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
      // Re-pricing without leaving the sheet. The sender refused because the device's row
      // moved, so the author is holding a screen full of numbers the app has just disowned -
      // and the way out must not be "close, find the button, hope it re-reads", because the
      // likeliest move is pressing confirm on the stale quote a second time.
      onRequote: ask.localArticleId == null
          ? null
          : (stale) async {
              final fresh = await flow.requote(stale);
              return fresh is NotionWriteBackReady ? fresh.ask : null;
            },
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

  /// Both verbs, guarded and recorded. One wrapper rather than two paths, because the two
  /// hazards are the same shape: a promise about the device's row, and a row in the workspace
  /// that the device must remember.
  ///
  /// The guard runs **before the first request** - not before the screen opened. That is the
  /// only moment that matters: the author has just pressed confirm on numbers this app quoted,
  /// and anything the editor saved after that moment is content the author never showed
  /// Notion. A refused send is cheap (one local read, nothing on the wire); a send that ships
  /// an unseen revision is the failure the whole confirmation screen exists to prevent.
  ///
  /// [NotionArticleWriter]'s own contract survives both halves: the stream still ends after its
  /// terminal event, and a caller that stops listening still does not stop the requests already
  /// on their way.
  @override
  Stream<NotionWriteBackResult> write(NotionWriteAsk ask) =>
      _guarded(ask, () => _inner.write(ask));

  @override
  Stream<NotionWriteBackResult> create(NotionWriteAsk ask) =>
      _guarded(ask, () => _inner.create(ask));

  /// Stops a send whose agreement has fallen behind the device, then records what the send
  /// made.
  Stream<NotionWriteBackResult> _guarded(
    NotionWriteAsk ask,
    Stream<NotionWriteBackResult> Function() start,
  ) async* {
    final stale = await _flow.stalenessOf(ask);
    if (stale != null) {
      // Nothing was sent. `NotionWriteBackRefused` is the only honest event here: the
      // workspace is exactly as it was, and the screen's next step is a fresh quote rather
      // than a receipt to read.
      yield NotionWriteBackRefused(stale);
      return;
    }
    yield* _recording(start(), ask);
  }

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
    var fate = NotionProvenanceFate.notApplicable;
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
          fate = await _flow.rememberCreatedRow(ask, created);
        } on Object catch (error) {
          // The row exists in the workspace and the device could not be told about it. This
          // app cannot undo the create, so what is left is to say it out loud: the sheet's
          // own line about the row it made is built from the receipt, not from this record,
          // so the author still learns not to send again - and the warning is the record
          // this build left behind for whoever reads the logs.
          // No longer a swallowed fact and no longer only a log line: the queue entry written
          // *before* this call means the next look at this article finds the row and adopts it
          // instead of creating a second one, and `lost` carries that to the screen so the
          // author hears it from the app rather than from their own table.
          fate = NotionProvenanceFate.lost;
          AppLogger.error(
            'Notion created row $created, and its provenance record failed to write: '
            'the row was left in the pending queue so the next look can adopt it.',
            error: error,
          );
        }
      }
      yield switch (result) {
        NotionWriteBackDone(:final receipt)
            when fate != NotionProvenanceFate.notApplicable =>
          NotionWriteBackDone(receipt, provenance: fate),
        NotionWriteBackStopped(:final receipt, :final cause, :final failure)
            when fate != NotionProvenanceFate.notApplicable =>
          NotionWriteBackStopped(
            receipt: receipt,
            cause: cause,
            failure: failure,
            provenance: fate,
          ),
        _ => result,
      };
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
  // The revision check needs the device's own row, and the local library is registered by a
  // different module than the Notion source is - so it is looked up rather than required. When
  // it is missing, writes still go (a reader opening a workspace page has nothing to compare
  // against anyway) and `stalenessOf` says it skipped.
  final hasArticles = locator.isRegistered<LocalArticleRepository>();
  if (!hasArticles) {
    AppLogger.error(
      'notion write-back: LocalArticleRepository is not registered, so a write cannot be '
      'checked against the article the author confirmed.',
    );
  }
  return NotionWriteBackFlow(
    settings: locator<NotionSourceSettings>(),
    provenance: locator<ArticleProvenanceStore>(),
    writer: locator<NotionArticleWriter>(),
    client: locator<NotionClient>(),
    blockMapper: locator<NotionBlockMapper>(),
    currentArticle: hasArticles
        ? _currentArticleOf(locator<LocalArticleRepository>())
        : null,
  );
}

/// The repository's answer as the one question the flow asks: what does this row say now.
///
/// The port already separates the two answers, and this adapter must not collapse them:
/// `right(null)` is "there is no such row" (the author deleted it, so the quote belongs to
/// nothing - `copyMoved`), while `left(failure)` is "the device could not say". The second
/// one is rethrown rather than returned, because a flow that read it as the first would tell
/// the author their article is gone when what actually failed was this app's own database.
/// [NotionWriteBackFlow.stalenessOf] catches it and answers `deviceUnreadable`.
Future<LocalArticle?> Function(String localArticleId) _currentArticleOf(
  LocalArticleRepository repository,
) {
  return (String localArticleId) async {
    final found = await repository.get(localArticleId);
    return found.fold((failure) => throw failure, (article) => article);
  };
}
