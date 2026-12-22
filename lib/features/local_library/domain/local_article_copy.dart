import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';

/// What the device was told about the article it is being asked to copy.
///
/// Deliberately not the source's own article type: the Local library must stay
/// readable with no backend registered at all (its module is the device half of
/// `sourceModules`), so the copy decides from a record the caller fills in. The
/// viewer that holds a real article builds this from it, and a test can build it
/// from nothing.
///
/// [placeholderCount] and the three booleans are the *fidelity* facts: what the
/// source has that a device row cannot hold. They are carried in rather than
/// rediscovered so the report can never claim a loss the source did not have.
class ArticleCopyDraft {
  const ArticleCopyDraft({
    required this.origin,
    required this.originNamespace,
    required this.title,
    required this.body,
    required this.originUpdatedAt,
    this.authoredAt,
    this.summary = '',
    this.tags = const [],
    this.placeholderCount = 0,
    this.hasCover = false,
    this.hasAuthor = false,
    this.categoryCount = 0,
    this.hadStructuredBody = false,
  });

  /// Which article this came from, as its source names it.
  final ArticleRef origin;

  /// Which one of that source (`notion:<data source id>`, or an origin).
  final String originNamespace;

  final String title;
  final String body;
  final String summary;
  final List<String> tags;

  /// The source's stamp, for the report's "上游最后编辑于" line.
  final DateTime originUpdatedAt;

  /// The explicit authoring date from the source's own date field, or null
  /// when the source had none. Never filled from [originUpdatedAt].
  final DateTime? authoredAt;

  /// Spots in [body] the source could not express (ADR 0014's loss list).
  final int placeholderCount;

  /// The source has a cover image this row will not carry.
  final bool hasCover;

  /// The source names an author a device row has no field for.
  final bool hasAuthor;

  /// How many categories the source files the article under; the library keeps
  /// folders and tags, not a source's taxonomy.
  final int categoryCount;

  /// The source held the body as blocks, and [body] is its Markdown rendering.
  final bool hadStructuredBody;
}

/// What copying one article would do to the library.
enum LocalArticleCopyKind {
  /// Nothing on the device came from that article, so a row is created.
  create,

  /// A record says this device copied it, but the row is gone - deleted by a
  /// path that outran the record, or by a repair. A new row is created and the
  /// record follows it.
  recreate,

  /// The row is the copy, it has not been edited, and the source's text differs
  /// from it: the copy is brought up to date.
  refresh,

  /// The row and the source say the same thing, so nothing is written.
  unchanged,

  /// The source's text differs **and** the reader has edited the copy. Writing
  /// would choose one text over the other, so the plan refuses (ADR 0005's
  /// "reject the write and say so" is the same rule ADR 0014 meets here).
  conflict,
}

/// Stable codes for what a copy could not carry over.
///
/// The presentation layer turns these into sentences; a code the screen cannot
/// word is a shrug in the middle of a promise.
abstract final class LocalArticleCopyLossCodes {
  /// The source names an author; a device row has nowhere to put one.
  static const author = 'copy.author_dropped';

  /// The source has a cover. Copying its URL would hotlink an address the
  /// source controls - and Notion's are signed and expire in about an hour.
  static const cover = 'copy.cover_not_copied';

  /// The body carries placeholder spans the source could not express.
  static const placeholders = 'copy.body_placeholders';

  /// The source files the article under categories; the library's own
  /// organisation is folders and tags.
  static const categories = 'copy.categories_dropped';

  /// The source's body was structured blocks, and the copy holds their
  /// Markdown rendering.
  static const structuredBody = 'copy.body_flattened';
}

/// The code of a copy that wrote nothing, and why.
abstract final class LocalArticleCopyRefusalCodes {
  /// Both sides changed; the reader's own text stays on the device.
  static const conflict = 'copy.conflict';
}

/// What one copy would do, decided before anything is written.
///
/// The same shape `buildLocalArticleImportPlan` established for backups: a
/// screen can list it, the writer below can only act on it, and the decision
/// about an article the reader may have edited is made in pure Dart where a test
/// can reach it.
class LocalArticleCopyPlan {
  const LocalArticleCopyPlan({
    required this.kind,
    required this.losses,
    this.proposed,
    this.existing,
    this.provenance,
    this.placeholderCount = 0,
    this.categoryCount = 0,
  });

  final LocalArticleCopyKind kind;

  /// The row the copy would write, for [LocalArticleCopyKind.create],
  /// [LocalArticleCopyKind.recreate] and [LocalArticleCopyKind.refresh]. Null for
  /// the two kinds that write nothing - which is how the writer refuses to
  /// invent a row the plan did not name.
  final LocalArticle? proposed;

  /// The device's copy, when there is one. Its revision is the fence a refresh
  /// commits against.
  final LocalArticle? existing;

  /// The record this copy has, if any: [copiedAt] is what a refresh keeps, and
  /// the reason it can say "you copied this on ...".
  final ArticleProvenance? provenance;

  /// What the copy cannot carry, as codes.
  final List<String> losses;

  final int placeholderCount;

  /// How many categories the source files the article under. Carried beside the
  /// code so the sentence can name a number instead of saying "some".
  final int categoryCount;

  bool get writesAnything =>
      proposed != null &&
      kind != LocalArticleCopyKind.unchanged &&
      kind != LocalArticleCopyKind.conflict;

  bool get hasLosses => losses.isNotEmpty;
}

/// Decides what copying [draft] would do, given what the device already holds.
///
/// The rules, in order, and why each is where it is:
///
/// 1. no record → create. The plain case.
/// 2. a record whose row is gone → recreate. The row was deleted on purpose, so
///    the app does not treat the record as a reason to refuse a new copy; it
///    writes a new row and moves the record onto it.
/// 3. the source's text is what the row already says → unchanged. A second tap
///    on "copy" is not an edit, and a copy that bumps `updated_at` on no change
///    would reorder the library for nothing.
/// 4. the text differs **and** the row has been edited since the copy →
///    conflict. The reader's text wins by default: it is the one on this device,
///    the one they typed, and the one nothing else has a copy of.
/// 5. the text differs and the row is untouched since the copy → refresh. Nothing
///    of the reader's can be lost, because there is none.
///
/// "Edited since the copy" is the row's revision against the one the record
/// carries - not a timestamp comparison. A revision moves on every saved change
/// and on nothing else, which is exactly the question.
LocalArticleCopyPlan buildLocalArticleCopyPlan({
  required ArticleCopyDraft draft,
  required ArticleProvenance? provenance,
  required LocalArticle? existing,
  required DateTime now,
  required String Function() newId,
  String? folder,
}) {
  final losses = _lossesFor(draft);
  if (provenance == null) {
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.create,
      proposed: _rowFor(draft, id: newId(), folder: folder, now: now),
      losses: losses,
      placeholderCount: draft.placeholderCount,
      categoryCount: draft.categoryCount,
    );
  }
  if (existing == null) {
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.recreate,
      proposed: _rowFor(draft, id: newId(), folder: folder, now: now),
      provenance: provenance,
      losses: losses,
      placeholderCount: draft.placeholderCount,
      categoryCount: draft.categoryCount,
    );
  }
  if (!_textDiffers(draft, existing)) {
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.unchanged,
      existing: existing,
      provenance: provenance,
      losses: losses,
      placeholderCount: draft.placeholderCount,
      categoryCount: draft.categoryCount,
    );
  }
  if (draft.originUpdatedAt == provenance.originUpdatedAt) {
    // Nothing has moved upstream since the copy, so whatever the row says now
    // is the reader's own doing and there is no new text to bring in. This is
    // a no-op, not a conflict: a conflict needs two sides that disagree, and
    // only one side has spoken since.
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.unchanged,
      existing: existing,
      provenance: provenance,
      losses: losses,
      placeholderCount: draft.placeholderCount,
      categoryCount: draft.categoryCount,
    );
  }
  if (existing.revision != provenance.localRevision) {
    return LocalArticleCopyPlan(
      kind: LocalArticleCopyKind.conflict,
      existing: existing,
      provenance: provenance,
      losses: losses,
      placeholderCount: draft.placeholderCount,
      categoryCount: draft.categoryCount,
    );
  }
  return LocalArticleCopyPlan(
    kind: LocalArticleCopyKind.refresh,
    proposed: _rowFor(
      draft,
      id: existing.id,
      folder: folder ?? existing.folder,
      now: now,
      createdAt: existing.createdAt,
      revision: existing.revision,
    ),
    existing: existing,
    provenance: provenance,
    losses: losses,
    placeholderCount: draft.placeholderCount,
    categoryCount: draft.categoryCount,
  );
}

/// The row a copy writes: the source's text, in the library's own shape.
///
/// The device's timestamps, never the source's - `createdAt` is when this device
/// came to hold the article.
LocalArticle _rowFor(
  ArticleCopyDraft draft, {
  required String id,
  required String? folder,
  required DateTime now,
  DateTime? createdAt,
  int revision = 0,
}) {
  LocalArticleIds.ensureLocalId(id);
  return LocalArticle(
    id: id,
    title: draft.title,
    body: draft.body,
    summary: draft.summary,
    tags: List<String>.unmodifiable(draft.tags),
    folder: folder,
    createdAt: createdAt ?? now,
    updatedAt: now,
    authoredAt: draft.authoredAt?.toUtc(),
    revision: revision,
  );
}

/// Whether the source says anything the row does not already hold.
bool _textDiffers(ArticleCopyDraft draft, LocalArticle existing) =>
    draft.title != existing.title ||
    draft.body != existing.body ||
    draft.summary != existing.summary ||
    !_sameTags(draft.tags, existing.tags) ||
    draft.authoredAt?.toUtc() != existing.authoredAt?.toUtc();

bool _sameTags(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The loss list, from the facts the source actually had.
List<String> _lossesFor(ArticleCopyDraft draft) => [
  if (draft.hasAuthor) LocalArticleCopyLossCodes.author,
  if (draft.hasCover) LocalArticleCopyLossCodes.cover,
  if (draft.placeholderCount > 0) LocalArticleCopyLossCodes.placeholders,
  if (draft.categoryCount > 0) LocalArticleCopyLossCodes.categories,
  if (draft.hadStructuredBody) LocalArticleCopyLossCodes.structuredBody,
];

/// What one copy ended up doing.
class LocalArticleCopyReport {
  const LocalArticleCopyReport({
    required this.kind,
    this.articleId,
    this.losses = const [],
    this.refusalCode,
    this.failureCode,
    this.placeholderCount = 0,
  });

  final LocalArticleCopyKind kind;

  /// The device row the copy made or left alone. Null when nothing could be
  /// named: a refused write has no row of its own.
  final String? articleId;

  final List<String> losses;
  final int placeholderCount;

  /// [LocalArticleCopyRefusalCodes.conflict] when the plan itself refused.
  final String? refusalCode;

  /// The stable code of a write the store refused, for a library that moved
  /// between the preview and the confirmation.
  final String? failureCode;

  bool get wrote =>
      kind == LocalArticleCopyKind.create ||
      kind == LocalArticleCopyKind.recreate ||
      kind == LocalArticleCopyKind.refresh;
}

/// Writes a plan, and nothing the plan did not name.
///
/// Three rules, all of them the reason a plan exists:
///
/// * a create goes through `LocalArticleRepository.create`, which answers a
///   conflict when the id appeared in the meantime rather than overwriting it;
/// * a refresh commits against the revision the preview saw, so a row edited in
///   another open editor between sheet and confirmation is refused - the reader
///   of *that* editor gets to decide, not this copy;
/// * the record is written **after** the row, and only for the row that landed.
///   A record for a row that was refused would tell the next copy it already
///   happened, and the article would be missing with the app claiming otherwise.
///
/// A refresh passes [ArticleProvenance.copiedAt] as the buffer it absorbed: an
/// unsaved buffer saved after the original copy is newer text than this refresh
/// knows about, and dropping it would throw away something the reader never
/// saved but did type.
Future<LocalArticleCopyReport> applyLocalArticleCopy({
  required LocalArticleCopyPlan plan,
  required LocalArticleRepository repository,
  required ArticleProvenanceStore provenance,
  required ArticleCopyDraft draft,
  required DateTime now,
}) async {
  final proposed = plan.proposed;
  if (proposed == null) {
    return _report(
      plan,
      articleId: plan.existing?.id,
      refusalCode: plan.kind == LocalArticleCopyKind.conflict
          ? LocalArticleCopyRefusalCodes.conflict
          : null,
    );
  }
  final saved = switch (plan.kind) {
    LocalArticleCopyKind.create ||
    LocalArticleCopyKind.recreate => await repository.create(proposed),
    LocalArticleCopyKind.refresh => await repository.commit(
      proposed,
      expectedRevision: proposed.revision,
      absorbsAutosaveSavedAtOrBefore: plan.provenance?.copiedAt,
    ),
    LocalArticleCopyKind.unchanged || LocalArticleCopyKind.conflict =>
      // `writesAnything` is false for these, and the writer says so without
      // touching the store. Reached only by a caller that built a plan with a
      // row and a no-write kind, which `buildLocalArticleCopyPlan` never does.
      Right<Failure, LocalArticle>(proposed),
  };
  return saved.fold<Future<LocalArticleCopyReport>>(
    (failure) async => _report(
      plan,
      articleId: plan.existing?.id,
      failureCode: failure.code ?? failure.kind.name,
    ),
    (row) async {
      // A refresh extends the copy that already happened, so its record keeps
      // the date the device first took the article. A create or a recreate made
      // a *new* row just now, and saying otherwise would date a row that did not
      // exist then.
      final keepsOriginalDate = plan.kind == LocalArticleCopyKind.refresh;
      await provenance.record(
        ArticleProvenance(
          localArticleId: row.id,
          origin: draft.origin,
          originNamespace: draft.originNamespace,
          originTitle: draft.title,
          copiedAt: keepsOriginalDate ? plan.provenance?.copiedAt ?? now : now,
          originUpdatedAt: draft.originUpdatedAt,
          localRevision: row.revision,
        ),
      );
      return _report(plan, articleId: row.id);
    },
  );
}

LocalArticleCopyReport _report(
  LocalArticleCopyPlan plan, {
  String? articleId,
  String? refusalCode,
  String? failureCode,
}) => LocalArticleCopyReport(
  kind: plan.kind,
  articleId: articleId,
  losses: plan.losses,
  placeholderCount: plan.placeholderCount,
  refusalCode: refusalCode,
  failureCode: failureCode,
);

/// Copies a source's article into the device library.
///
/// The port a page holds, for the same reason `LocalArticleImporter` is a port:
/// the viewer can be driven through a whole copy without a file system or a
/// second source, and a Local-only launch still answers it.
///
/// Implementations must not read the source themselves. The caller already
/// resolved it - through the article's own repository, which is the only place
/// that knows how to fetch it - and a copier that went looking would be reading
/// whatever source happens to be active rather than the article on screen.
abstract interface class LocalArticleCopier {
  /// What copying [draft] would do.
  Future<LocalArticleCopyPlan> plan(ArticleCopyDraft draft, {String? folder});

  /// Applies [plan] and reports what happened.
  Future<LocalArticleCopyReport> apply({
    required ArticleCopyDraft draft,
    required LocalArticleCopyPlan plan,
    String? folder,
  });
}
