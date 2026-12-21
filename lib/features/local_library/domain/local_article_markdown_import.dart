import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';

/// Why one Markdown file, or one whole selection, did not come in.
///
/// Its own enum rather than values bolted onto [LocalArticleFormatIssue], because
/// the two readers meet different files: the backup reader judges a file that
/// promises a checksum, and every value it can name has a sentence in
/// `localLibraryImportIssue`. Markdown files promise nothing of the kind, and
/// adding codes to the shared enum would force the *backup* sheet to write
/// sentences for refusals it can never reach - the exhaustive switch would be
/// satisfied by lies.
enum LocalArticleMarkdownIssue {
  /// This one file is larger than the per-file cap, so it was skipped while the
  /// rest of the selection went through.
  tooLarge,

  /// The bytes are not UTF-8 text, so there is nothing to read as Markdown.
  notText,

  /// Nothing an article is made of: no title to infer and no text to read. The
  /// owner's bar for treating a file as an article at all, so an empty file is
  /// refused by name instead of joining the library as a blank row.
  noContent,

  /// A Word document, recognized by what the container holds rather than by the
  /// extension the author kept: this build writes those files and cannot read one
  /// back, so the author is told which direction is missing.
  wordDocument,

  /// The selection holds more files than one import takes. Nothing was read,
  /// because the answer is "pick a smaller group", not "this file is bad".
  tooManyFiles,

  /// The selection's bytes together are more than one import holds. Nothing was
  /// read, for the same reason: the sizes are summed before the first file opens.
  tooManyBytes,
}

/// A whole selection refused before it was read, because of its size rather than
/// any one file's. [issue] is [LocalArticleMarkdownIssue.tooManyFiles] or
/// [LocalArticleMarkdownIssue.tooManyBytes]; the counts ride along so the log can
/// say what the author actually asked for.
class LocalArticleMarkdownBatchLimit implements Exception {
  const LocalArticleMarkdownBatchLimit(
    this.issue, {
    required this.fileCount,
    required this.totalBytes,
  });

  final LocalArticleMarkdownIssue issue;
  final int fileCount;
  final int totalBytes;

  @override
  String toString() =>
      'LocalArticleMarkdownBatchLimit(${issue.name}, $fileCount files, '
      '$totalBytes bytes)';
}

/// One Markdown file the author picked, already read into text.
///
/// Text rather than bytes, because turning characters into an article is a pure
/// function, while the byte-level questions - is this UTF-8, how large is it -
/// belong to the platform seam in `data/`, where they can be answered before
/// anything is put in memory.
///
/// [modifiedAt] is the file's own modification time when the platform could say
/// one, and null when it could not: a picker that hands back bytes has no clock to
/// report. The two must stay distinguishable, because "this file has no date" is
/// an answer the author is entitled to, while "nobody looked" is not.
class LocalArticleMarkdownFile {
  const LocalArticleMarkdownFile({
    required this.name,
    required this.text,
    this.modifiedAt,
  });

  /// The file's display name, for the rows a report has to name. Never an
  /// identity: two files called `draft.md` in two vaults are two articles, and the
  /// same article copied to a new path is one article.
  final String name;
  final String text;
  final DateTime? modifiedAt;
}

/// What a selection became: the files that could be read, and the ones that
/// could not, each named.
///
/// Lives in the domain because it holds no platform type - a name, text, a clock -
/// which is what lets the page depend on [LocalArticleMarkdownImporter] instead of
/// on a picker, and lets a test drive a whole batch without a file system.
class LocalMarkdownSelection {
  const LocalMarkdownSelection({required this.files, required this.refusals});

  final List<LocalArticleMarkdownFile> files;
  final List<LocalArticleMarkdownRefusal> refusals;

  bool get isNothing => files.isEmpty;
}

/// Asks for files and reads them, as one batch.
///
/// The Markdown twin of [LocalArticleImporter], and a separate port rather than a
/// second method on it because the two answer different questions: one returns a
/// backup (one file, whole library, checksum promised) and the other a selection
/// (many files, no promises, refused one at a time). Implementations live in
/// `data/`; the two things they may not do are report a cancellation as a failure,
/// and half-read a file they have refused.
abstract interface class LocalArticleMarkdownImporter {
  /// Asks for files and reads them. `null` is the author's own answer - they
  /// changed their mind - and leaves the library untouched.
  ///
  /// Throws [LocalArticleMarkdownBatchLimit] when the *selection* is too big, which
  /// is the only refusal with no file to blame.
  Future<LocalMarkdownSelection?> requestMarkdownFiles();
}

/// What one picked file became, with the two things a report has to say about it.
class LocalArticleMarkdownArticle {
  const LocalArticleMarkdownArticle({
    required this.fileName,
    required this.article,
    required this.notes,
    required this.authoredDateSource,
    required this.usedFallbackTag,
  });

  final String fileName;
  final LocalArticle article;

  /// What could not be carried across, including a date the file named but this
  /// app could not read. Shown per row, because "your file said `date: 上个月`" is
  /// an answer only the author can act on.
  final List<ConversionNote> notes;

  /// Whether [LocalArticle.authoredAt] is the author's claim, the file system's
  /// clock, or absent.
  final LocalArticleAuthoredDateSource authoredDateSource;

  /// Whether the article landed in the catch-all tag because its file named none.
  final bool usedFallbackTag;
}

/// A file that was not imported, with the reason a screen can put into words.
class LocalArticleMarkdownRefusal {
  const LocalArticleMarkdownRefusal({
    required this.fileName,
    required this.issue,
  });

  final String fileName;
  final LocalArticleMarkdownIssue issue;
}

/// A whole selection read into articles: what arrived, what repeated an earlier
/// pick, and what was refused.
class LocalArticleMarkdownReading {
  const LocalArticleMarkdownReading({
    required this.articles,
    required this.duplicates,
    required this.refusals,
  });

  /// One article per *distinct* content, in the order the files were picked.
  final List<LocalArticleMarkdownArticle> articles;

  /// Files whose content already appeared earlier in the same selection.
  final List<String> duplicates;
  final List<LocalArticleMarkdownRefusal> refusals;

  bool get hasAnythingToImport => articles.isNotEmpty;
}

/// The id a Markdown file's article gets: a digest of the file's own text.
///
/// Identity is the text in the codec's one canonical form
/// ([LocalArticleCodec.canonicalMarkdownText]) - which is also the form the article
/// is *decoded from*, so an id and the content it names cannot drift apart. Three
/// promises at once:
///
/// * pressing the same files in again names the same rows, so a repeat import
///   reports "already here" instead of doubling the library - the owner's rule for
///   a 200-file selection;
/// * a file's name and folder are not identity, so copying a vault somewhere else
///   does not invent a second article;
/// * and the modification time is not identity either, so re-saving a note without
///   changing a word does not either;
/// * and neither is the file's *edge*: a note saved with one blank line more than
///   last time is the commonest way a re-import would otherwise double a row, so the
///   canonical form trims the end of the file - and, because the article is decoded
///   from that same form, the row it names holds exactly that text. Interior
///   whitespace is left alone on purpose: two trailing spaces are Markdown's hard
///   break, so they are part of the text, and a note that gained one has genuinely
///   changed. Both halves are pinned in `markdown_import_test.dart`, at the level of
///   the *plan* and the written rows, not just the id.
///
/// The consequence is stated in [LocalArticleIds.fromDigest]: an **edited file is a
/// different article**, and this import never removes the older row because of it.
/// That is the price of refusing a file's name as a key, and the confirm sheet says
/// it before the author agrees, because two versions of one note on the device is a
/// mess the author can see and clean up, while one version quietly replaced is not.
String markdownImportId(String text) =>
    LocalArticleIds.fromDigest(LocalArticleCodec.canonicalMarkdownText(text));

/// Reads a whole selection of Markdown files into articles.
///
/// Pure Dart over [LocalArticleMarkdownFile], so a test can hand it a thousand
/// files and a fixed clock; the picker, the byte reads and the size limits live
/// behind [LocalArticleMarkdownImporter] in `data/`. Nothing here writes, and
/// nothing here decides what happens to a row that already exists -
/// [buildLocalArticleMarkdownPlan] does that, with the library in hand.
///
/// Deduplication happens here rather than in the plan because it is a fact about
/// *this selection*: the same file picked twice in one batch is one article, and
/// the second copy has nothing to compare against yet. Naming the collapsed files
/// matters - an author who picked 20 files and is told "18 articles" is entitled to
/// know which two were the same text.
LocalArticleMarkdownReading readMarkdownImportBatch({
  required List<LocalArticleMarkdownFile> files,
  required DateTime now,
  List<LocalArticleMarkdownRefusal> unread = const [],
}) {
  final articles = <LocalArticleMarkdownArticle>[];
  final duplicates = <String>[];
  // Starts with what the platform could not read, so one list carries every file
  // that did not come in and the sheet has one place to look.
  final refusals = <LocalArticleMarkdownRefusal>[...unread];
  final seen = <String>{};

  for (final file in files) {
    final id = markdownImportId(file.text);
    if (!seen.add(id)) {
      duplicates.add(file.name);
      continue;
    }
    final decoded = LocalArticleCodec.decodeMarkdownFile(
      file.text,
      newId: id,
      now: now,
      fileModifiedAt: file.modifiedAt,
    );
    final article = decoded.article;
    if (article.title.trim().isEmpty && article.body.trim().isEmpty) {
      // Not an article by the only bar this import accepts: nothing to list it
      // under and nothing to read. Refusing names the file, so the author can fix
      // it; importing it would add a blank row they then have to hunt for.
      refusals.add(
        LocalArticleMarkdownRefusal(
          fileName: file.name,
          issue: LocalArticleMarkdownIssue.noContent,
        ),
      );
      continue;
    }
    articles.add(
      LocalArticleMarkdownArticle(
        fileName: file.name,
        article: article,
        notes: decoded.notes,
        authoredDateSource: decoded.authoredDateSource,
        usedFallbackTag: decoded.usedFallbackTag,
      ),
    );
  }
  return LocalArticleMarkdownReading(
    articles: articles,
    duplicates: duplicates,
    refusals: refusals,
  );
}

/// What a Markdown reading would do to the library, decided before a write.
class LocalArticleMarkdownPlan {
  const LocalArticleMarkdownPlan({
    required this.import,
    required this.collisions,
    required this.duplicates,
    required this.refusals,
    required this.datesFromFiles,
    required this.fallbackTagged,
  });

  /// The plan the writer runs. It holds only `add` and `unchanged` rows, which is
  /// what makes a Markdown import a one-way door with no overwrite behind it -
  /// see [collisions].
  final LocalArticleImportPlan import;

  /// Rows refused because an article with that id exists and does not match.
  ///
  /// By construction this list is empty: an id is a digest of the text, and the
  /// fields the comparison reads are all taken from that same text, so the same id
  /// cannot describe different content. It is kept anyway, and the writer is
  /// refused rather than allowed to guess, because the day a field enters
  /// [localArticleContentEquals] without entering the digest - or the other way
  /// round - the honest failure is "this row was not written", not an overwrite of
  /// an article the author never meant to touch. A real digest collision in a
  /// personal library is a birthday event past 2^32 files; a rule that only holds
  /// while nobody notices is the rule that fails.
  final List<LocalArticleMarkdownArticle> collisions;

  final List<String> duplicates;
  final List<LocalArticleMarkdownRefusal> refusals;

  /// How many of the rows about to be written take their date from the file's own
  /// modification time rather than from what the author wrote. Counted here rather
  /// than derived on screen, because the sheet has the plan and not the reading: a
  /// screen that recomputed this would need its own copy of the precedence rule.
  final int datesFromFiles;

  /// How many of them arrived with no tags and were filed under
  /// [LocalArticleCodec.fallbackTag]. Same reason, same warning.
  final int fallbackTagged;

  int get toAdd => import.added;
  int get alreadyHere => import.unchanged;

  /// Whether confirming this plan would write anything at all.
  bool get writesAnything => import.writesAnything;
}

/// Compares a Markdown reading with [current], the library as it is now.
///
/// Matching is by id and nothing else, exactly as the backup import matches: two
/// articles with the same title are two articles, and matching on the title would
/// turn an import into a rename. The rows that already hold this content are
/// reported as [LocalArticleImportKind.unchanged], which is the whole point of
/// deriving the id from the content in the first place.
LocalArticleMarkdownPlan buildLocalArticleMarkdownPlan({
  required LocalArticleMarkdownReading reading,
  required List<LocalArticle> current,
}) {
  final byId = <String, LocalArticle>{
    for (final article in current) article.id: article,
  };
  final entries = <LocalArticleImportEntry>[];
  final collisions = <LocalArticleMarkdownArticle>[];
  var datesFromFiles = 0;
  var fallbackTagged = 0;

  for (final row in reading.articles) {
    final existing = byId[row.article.id];
    if (existing == null) {
      if (row.authoredDateSource ==
          LocalArticleAuthoredDateSource.fileMetadata) {
        datesFromFiles++;
      }
      if (row.usedFallbackTag) {
        fallbackTagged++;
      }
      entries.add(
        LocalArticleImportEntry(
          kind: LocalArticleImportKind.add,
          incoming: row.article,
        ),
      );
      continue;
    }
    if (localArticleContentEquals(existing, row.article)) {
      entries.add(
        LocalArticleImportEntry(
          kind: LocalArticleImportKind.unchanged,
          incoming: row.article,
          existing: existing,
        ),
      );
      continue;
    }
    collisions.add(row);
  }

  return LocalArticleMarkdownPlan(
    // No checksum claim travels with a Markdown file, so the plan carries none:
    // see [LocalArticleImportPlan.checksumState] for why that is not `absent`.
    import: LocalArticleImportPlan(entries: entries, checksumState: null),
    collisions: collisions,
    duplicates: reading.duplicates,
    refusals: reading.refusals,
    datesFromFiles: datesFromFiles,
    fallbackTagged: fallbackTagged,
  );
}
