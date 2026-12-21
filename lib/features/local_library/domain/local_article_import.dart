import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';

/// What one article from a backup would do to the library.
enum LocalArticleImportKind {
  /// No article on this device has that id, so the row would be created.
  add,

  /// The device has that article and its content differs, so it would be
  /// replaced - which is the only case this import must never do quietly.
  update,

  /// The device already holds exactly this content, so nothing is written.
  unchanged,
}

/// One row of an import preview.
class LocalArticleImportEntry {
  const LocalArticleImportEntry({
    required this.kind,
    required this.incoming,
    this.existing,
  });

  final LocalArticleImportKind kind;
  final LocalArticle incoming;

  /// The device's own copy, for [LocalArticleImportKind.update]: its `revision`
  /// is the write condition the import commits against, and holding it here is
  /// what lets the preview be honest about replacing something.
  final LocalArticle? existing;
}

/// What an import would do, decided before anything is written.
///
/// This is the half ADR 0008 left open: `decodeBackup` could always read a
/// file, and refusing to wire it was correct as long as "what happens to an
/// article that already exists?" had no answer. It has one now - say it, count
/// it, and let the author confirm - so the plan is the answer in data form: a
/// UI can list it, and the writer below can only act on it. There is no
/// `duplicates` field on the plan: ids are unique because `decodeBackup`
/// refuses a file that repeats one, and a field that can only ever be empty is
/// a promise nobody checked.
class LocalArticleImportPlan {
  const LocalArticleImportPlan({
    required this.entries,
    required this.checksumState,
  });

  final List<LocalArticleImportEntry> entries;

  /// Whether the file proved itself complete, or `null` when the rows came from
  /// somewhere that never promised a checksum at all.
  ///
  /// Carried into the preview because an author deciding what to overwrite
  /// deserves to know how much the file is trusted; a file that failed its
  /// checksum never reaches this object. Null is not [LocalArticleBackupChecksum.absent]:
  /// "absent" means *a backup file from before checksums existed*, which is a
  /// thing to warn about, while a Markdown import never offered a checksum to
  /// check, and a sheet that warned about it would be warning about a promise
  /// nobody was asked to make.
  final LocalArticleBackupChecksum? checksumState;

  int count(LocalArticleImportKind kind) =>
      entries.where((entry) => entry.kind == kind).length;

  int get added => count(LocalArticleImportKind.add);
  int get updated => count(LocalArticleImportKind.update);
  int get unchanged => count(LocalArticleImportKind.unchanged);

  /// Whether confirming this plan would write anything at all.
  bool get writesAnything => added > 0 || updated > 0;
}

/// Compares a decoded backup with [current] - the library as it is now.
///
/// Matching is by article id and nothing else: two articles with the same title
/// are two articles (the editor can make those on purpose), and matching on the
/// title would turn an import into a rename. Content means the fields the
/// author wrote - `title`, `body`, `summary`, `tags`, `folder` - and not
/// `revision` or the timestamps, which describe this device's history rather
/// than the text.
LocalArticleImportPlan buildLocalArticleImportPlan({
  required LocalArticleBackup backup,
  required List<LocalArticle> current,
}) {
  final byId = <String, LocalArticle>{
    for (final article in current) article.id: article,
  };
  return LocalArticleImportPlan(
    checksumState: backup.checksumState,
    entries: [
      for (final incoming in backup.articles)
        _entryFor(incoming: incoming, existing: byId[incoming.id]),
    ],
  );
}

/// One row of the preview: what this article from the file would do here.
LocalArticleImportEntry _entryFor({
  required LocalArticle incoming,
  required LocalArticle? existing,
}) {
  if (existing == null) {
    return LocalArticleImportEntry(
      kind: LocalArticleImportKind.add,
      incoming: incoming,
    );
  }
  final kind = _sameContent(existing, incoming)
      ? LocalArticleImportKind.unchanged
      : LocalArticleImportKind.update;
  return LocalArticleImportEntry(
    kind: kind,
    incoming: incoming,
    existing: existing,
  );
}

/// Whether two rows hold the same article, ignoring the device's own bookkeeping.
///
/// Public because the Markdown import decides the same question about the same
/// rows, and a second copy of the rule is a rule that drifts: it is exactly this
/// list that has to agree with the digest the importer makes an id from
/// (`markdownImportId`), because the two together are what make a repeat import
/// report "already here" rather than "replace it".
///
/// The comparison is *exact*, and it is allowed to be because the two sides are
/// derived from one canonical form: [LocalArticleCodec.canonicalMarkdownText] is both
/// what the id digests and what the decoder stores as the body, so two files naming
/// the same row cannot disagree about what that row says. Where a row was written by
/// something else - the editor, a backup - and now differs from the file only in
/// trailing whitespace, this answers "different", and the plan refuses the row rather
/// than overwriting the author's text. That is the safe direction: nothing is lost,
/// and the sheet names the file.
///
/// `authoredAt` is deliberately **not** compared, and that is the same choice the
/// id makes: a date the file system supplied is not the author's content, so
/// re-saving a note (which refreshes the modification time) must not read as a
/// changed article. A date the front matter named *is* in the id, so a file whose
/// stated date changed is a different article by the importer's own rule.
bool localArticleContentEquals(LocalArticle a, LocalArticle b) =>
    a.title == b.title &&
    a.body == b.body &&
    a.summary == b.summary &&
    a.folder == b.folder &&
    _sameTags(a.tags, b.tags);

bool _sameContent(LocalArticle a, LocalArticle b) =>
    localArticleContentEquals(a, b);

/// Tag lists compared in order, because the order is what the reader sees.
///
/// Not `a.tags == b.tags`: list equality in Dart is identity, so that would
/// report every row as changed and make the whole preview meaningless.
bool _sameTags(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

/// One row that could not be written, with the stable failure code that says
/// why (`LocalArticleFailureCodes.conflict` is the interesting one: the device
/// copy changed while the author was reading the preview).
class LocalArticleImportFailure {
  const LocalArticleImportFailure({required this.article, required this.code});

  final LocalArticle article;
  final String code;
}

/// What running a plan produced.
class LocalArticleImportReport {
  const LocalArticleImportReport({
    required this.added,
    required this.updated,
    required this.unchanged,
    required this.failures,
  });

  final int added;
  final int updated;
  final int unchanged;
  final List<LocalArticleImportFailure> failures;

  bool get clean => failures.isEmpty;
}

/// Writes a plan, and nothing the plan did not name.
///
/// Two rules make this safe to run after a delay: an add goes through
/// `LocalArticleRepository.create`, which answers a conflict when the id
/// appeared in the meantime instead of overwriting it; and an update goes
/// through `commit` with the revision the preview saw, so a device copy edited
/// while the author was reading the sheet is refused rather than replaced.
/// Nothing is retried, nothing is reordered to "help", and every row that was
/// refused is listed in the report - a partially applied import that reports
/// only its successes would be the silent overwrite the plan exists to prevent.
Future<LocalArticleImportReport> applyLocalArticleImport({
  required LocalArticleImportPlan plan,
  required LocalArticleRepository repository,
}) async {
  var added = 0;
  var updated = 0;
  var unchanged = 0;
  final failures = <LocalArticleImportFailure>[];

  for (final entry in plan.entries) {
    switch (entry.kind) {
      case LocalArticleImportKind.unchanged:
        unchanged++;
      case LocalArticleImportKind.add:
        final rejection = _rejected(await repository.create(entry.incoming));
        if (rejection == null) {
          added++;
        } else {
          failures.add(
            LocalArticleImportFailure(article: entry.incoming, code: rejection),
          );
        }
      case LocalArticleImportKind.update:
        final existing = entry.existing;
        if (existing == null) {
          // Cannot happen for a plan this file built; refusing loudly beats
          // guessing a revision, which is the number the write is fenced by.
          failures.add(
            LocalArticleImportFailure(
              article: entry.incoming,
              code: LocalArticleFailureCodes.storage,
            ),
          );
          continue;
        }
        final rejection = _rejected(
          await repository.commit(
            entry.incoming,
            expectedRevision: existing.revision,
          ),
        );
        if (rejection == null) {
          updated++;
        } else {
          failures.add(
            LocalArticleImportFailure(article: entry.incoming, code: rejection),
          );
        }
    }
  }
  return LocalArticleImportReport(
    added: added,
    updated: updated,
    unchanged: unchanged,
    failures: failures,
  );
}

/// The stable code of a refused write, or null when the write went through.
///
/// A refusal is remembered per row instead of aborting the loop: the rows the
/// import did not touch stay exactly as the author left them, and the report
/// says which ones those were.
String? _rejected(Either<Failure, LocalArticle> result) => result.fold<String?>(
  (failure) => failure.code ?? failure.kind.name,
  (_) => null,
);

/// Asking the author for a backup file, behind the port the page holds.
///
/// This is the one place the feature reads bytes that another app wrote, so it
/// is a port for exactly the reason [LocalArticleExporter] is one: the page can
/// be driven through a whole import without a file system, and a Local-only
/// launch - no client, no session - can still offer it.
///
/// Implementations live in `data/`; the two things they may not do are report a
/// cancellation as a failure, and half-read a file they have refused.
abstract interface class LocalArticleImporter {
  /// Asks for a file and reads it as a backup.
  ///
  /// `null` is the author's own answer - they changed their mind - and must
  /// leave the library and the notice area exactly as they were. A file that
  /// cannot be imported throws [LocalArticleFormatException] carrying the
  /// [LocalArticleFormatIssue] the screen turns into a sentence.
  Future<LocalArticleBackup?> requestBackup();
}
