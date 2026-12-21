import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Markdown batch import, at the only layer that decides anything: a
/// selection of files becomes a set of rows, an id each, plus the counts a
/// sheet has to state before the author agrees.
///
/// Nothing here touches a picker or a disk on purpose - the platform is a seam
/// behind [LocalArticleMarkdownImporter], and the property worth pinning is the
/// identity rule, which is pure: it has to hold for the same text arriving
/// twice, arriving from a different path, arriving with a refreshed clock, and
/// arriving inside one selection twice.
/// A front matter with a date, and one that cannot be read as a date - both long
/// enough that writing them inline pushes the line past what the formatter keeps.
const datedFrontMatter = '---\ndate: "2021-05-04T00:00:00Z"\n---\n# T\n\nx\n';
const unparseableDate = '---\ndate: 上个月\n---\n# T\n\nx\n';

/// The three answers of [LocalArticleAuthoredDateSource], spelled once so the
/// assertions that read them fit on a line a reviewer can compare.
const authoredFromFrontMatter = LocalArticleAuthoredDateSource.frontMatter;
const authoredFromFileMetadata = LocalArticleAuthoredDateSource.fileMetadata;
const noAuthoredDate = LocalArticleAuthoredDateSource.none;

const refusedNoContent = LocalArticleMarkdownIssue.noContent;

void main() {
  final now = DateTime.utc(2026, 12, 6, 9);
  final mtime = DateTime.utc(2024, 3, 1, 12);

  /// A file in the selection. `modifiedAt` defaults to [mtime], because most cases
  /// are about the text; a file the platform cannot date says so with [noClock]
  /// rather than with `modifiedAt: null`, since an optional named parameter cannot
  /// tell "no clock" from "not stated" - and the default then quietly *supplies* the
  /// clock, which is how two cases here once tested the opposite of their names.
  LocalArticleMarkdownFile file(
    String name, {
    String? text,
    DateTime? modifiedAt,
    bool noClock = false,
  }) => LocalArticleMarkdownFile(
    name: name,
    text: text ?? '# $name\n\n正文 about $name\n',
    modifiedAt: noClock ? null : (modifiedAt ?? mtime),
  );

  List<LocalArticle> library(List<LocalArticleMarkdownArticle> rows) => [
    for (final row in rows) row.article,
  ];

  /// The payload part of an id, without the `local:` prefix, so the vector
  /// assertions below read as digests rather than as string surgery.
  String digestOf(String payload) {
    final id = LocalArticleIds.fromDigest(payload);
    return id.substring(LocalArticleIds.prefix.length);
  }

  group('the digest is the published FNV-1a 64 value', () {
    // Identity is derived from this function for the life of every imported
    // row, so it is pinned to the reference values and not to its own output:
    // an implementation that drifted would rename every article the author has.
    test('the reference vectors', () {
      // The first three are the values the FNV-1a 64 reference publishes. The
      // fourth I checked against a second, independent implementation of the
      // published algorithm rather than against this file, which is the only way
      // the phrase "published vector" stays honest here - and it agrees.
      // Each id is the FNV-1a 64 value of the payload plus its byte length,
      // which closes the pairs where trailing bytes would cancel out.
      expect(digestOf(''), 'cbf29ce4842223250000');
      expect(digestOf('a'), 'af63dc4c8601ec8c0001');
      expect(digestOf('foobar'), '85944171f73967e80006');
      expect(digestOf('hello'), 'a430d84680aabd0b0005');
    });

    test('an id is a Local id and nothing else can be mistaken for one', () {
      final id = markdownImportId('# a\n');
      expect(LocalArticleIds.isLocalId(id), isTrue);
      expect(id, isNot(markdownImportId('# b\n')));
    });
  });

  group('the id is the content', () {
    test('the same text arriving twice names the same row', () {
      final first = readMarkdownImportBatch(
        files: [file('note.md', text: '# 标题\n\n同一篇\n')],
        now: now,
      );
      final again = readMarkdownImportBatch(
        files: [file('renamed-elsewhere.md', text: '# 标题\n\n同一篇\n')],
        now: now.add(const Duration(days: 30)),
      );
      final firstId = first.articles.single.article.id;
      final againId = again.articles.single.article.id;
      expect(againId, firstId);
    });

    test('line endings and a byte-order mark do not make a second article', () {
      final unix = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nbody\n')],
        now: now,
      );
      final windows = readMarkdownImportBatch(
        files: [file('a.md', text: '\uFEFF# T\r\n\r\nbody\r\n')],
        now: now,
      );
      expect(
        windows.articles.single.article.id,
        unix.articles.single.article.id,
      );
      // And the BOM did not eat the front-matter marker either: the two files
      // parsed to the same body, not one body with `---` text glued on.
      expect(
        windows.articles.single.article.body,
        unix.articles.single.article.body,
      );
    });

    test('a note that only gained a blank line is still one article', () {
      // The commonest accidental difference there is: an editor that saves with a
      // final newline, and one that does not. Without `trimRight` in the identity
      // this is the case that would double a row and read as "the import is
      // creating duplicates", so it is pinned here rather than left to the field.
      final tidy = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nsame\n')],
        now: now,
      );
      final untidy = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nsame\n\n   \n')],
        now: now,
      );
      expect(
        untidy.articles.single.article.id,
        tidy.articles.single.article.id,
      );
    });

    test('a trailing blank line is the same row, not a collision', () {
      // The defect this case pins. `markdownImportId` trimmed the end of the file
      // while the decoder stored the untrimmed text as the body - so the second
      // import reached the same row by id and then disagreed with it about what that
      // row says, and the plan answered with a *collision* on the author's own
      // unchanged note. Comparing ids alone cannot see that, so this asserts the
      // plan: the row is `alreadyHere`, nothing is refused, and nothing is an update.
      final first = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nbody\n')],
        now: now,
      );
      final again = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nbody\n\n   \n')],
        now: now,
      );
      final plan = buildLocalArticleMarkdownPlan(
        reading: again,
        current: library(first.articles),
      );
      expect(plan.alreadyHere, 1);
      expect(plan.toAdd, 0);
      expect(plan.collisions, isEmpty, reason: '同一篇没改过的笔记不能被报成撞库');
      expect(plan.writesAnything, isFalse);
      expect(
        plan.import.entries.where(
          (entry) => entry.kind == LocalArticleImportKind.update,
        ),
        isEmpty,
      );
      // And the article decoded from each file is the same article, field by field -
      // the invariant the id depends on, stated where it can actually be checked.
      expect(again.articles.single.article, first.articles.single.article);
    });

    test('a hard break inside the text is a change, not whitespace', () {
      // The other side of the same decision, stated so nobody "fixes" it by
      // trimming every line: two trailing spaces are Markdown's line break, so a
      // note that gained one says something different, and gets its own row.
      final wrapped = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nline one\nline two\n')],
        now: now,
      );
      final broken = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nline one  \nline two\n')],
        now: now,
      );
      expect(
        broken.articles.single.article.id,
        isNot(wrapped.articles.single.article.id),
      );
      // 正文里也说得出这句话：canonical 形式只砍文件末尾那一串空白，
      // 行内的两个空格是内容，不是可以顺手 trim 掉的东西。
      expect(
        broken.articles.single.article.body,
        contains('line one  \nline two'),
      );
      expect(
        wrapped.articles.single.article.body,
        isNot(endsWith('\n')),
        reason: 'id 与正文必须出自同一份 canonical 形式，末尾换行不算内容',
      );
      // And the plan treats it the way an edit should be treated: a second row,
      // never a collision over a row whose content the app has to guess about.
      final plan = buildLocalArticleMarkdownPlan(
        reading: broken,
        current: library(wrapped.articles),
      );
      expect(plan.toAdd, 1);
      expect(plan.collisions, isEmpty);
      expect(plan.alreadyHere, 0);
    });

    test('an edited file is a different article', () {
      // Stated as a test because it is the price of refusing a file's name as an
      // identity, and the sheet promises it. Nothing here deletes the older row.
      final before = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\n第一版\n')],
        now: now,
      );
      final after = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\n第二版\n')],
        now: now,
      );
      expect(
        after.articles.single.article.id,
        isNot(before.articles.single.article.id),
      );
    });

    test('one file picked twice in a batch is one article, and is named', () {
      final reading = readMarkdownImportBatch(
        files: [
          file('same.md', text: '# T\n\nx\n'),
          file('copy of same.md', text: '# T\n\nx\n'),
          file('other.md', text: '# T\n\ny\n'),
        ],
        now: now,
      );
      expect(reading.articles, hasLength(2));
      expect(reading.duplicates, ['copy of same.md']);
    });
  });

  group('a repeat import writes nothing', () {
    test('the same files a second time are all already here', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md'), file('b.md')],
        now: now,
      );
      final plan = buildLocalArticleMarkdownPlan(
        reading: reading,
        current: library(reading.articles),
      );
      expect(plan.toAdd, 0);
      expect(plan.alreadyHere, 2);
      expect(plan.writesAnything, isFalse);
      expect(plan.import.updated, 0);
    });

    test('a plan never contains an update, and a same-id mismatch is refused', () {
      // The impossible case, kept on purpose: an id is a digest of the text, so
      // the row it names cannot hold other content. If it ever did - a new field
      // in one rule and not the other, or a real collision - the import refuses
      // that row instead of overwriting an article nobody meant to touch.
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\n正文\n')],
        now: now,
      );
      final impostor = reading.articles.single.article.copyWith(
        body: '完全不同的正文',
      );
      final plan = buildLocalArticleMarkdownPlan(
        reading: reading,
        current: [impostor],
      );
      expect(plan.collisions, hasLength(1));
      expect(plan.toAdd, 0);
      expect(
        plan.import.entries.where(
          (entry) => entry.kind == LocalArticleImportKind.update,
        ),
        isEmpty,
        reason: 'Markdown 导入不能替换任何一行',
      );
    });
  });

  group('the date an article arrives with', () {
    test('the front matter wins over the file clock', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: datedFrontMatter)],
        now: now,
        unread: const [],
      );
      final row = reading.articles.single;
      expect(row.article.authoredAt, DateTime.utc(2021, 5, 4));
      expect(row.authoredDateSource, authoredFromFrontMatter);
    });

    test('with no front matter the file clock stands in, and says so', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nx\n', modifiedAt: mtime)],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.authoredAt, mtime);
      expect(row.authoredDateSource, authoredFromFileMetadata);
    });

    test('a clock from the future is not a date either', () {
      // The one thing the platform clock cannot be is a date the author wrote: a
      // modification time after the moment the app received the file is a skew or a
      // copy artifact. Rejecting it costs nothing (the article arrives with no date,
      // which is the truth) and it is the only defense there is against an import
      // stamping a publication date in the future - which a Notion date column would
      // then sort above everything the author has not written yet.
      final reading = readMarkdownImportBatch(
        files: [
          file(
            'a.md',
            text: '# T\n\nx\n',
            modifiedAt: now.add(const Duration(days: 2)),
          ),
        ],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.authoredAt, isNull);
      expect(row.authoredDateSource, noAuthoredDate);
    });

    test('a file with no clock reads as no date, never as today', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nx\n', noClock: true)],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.authoredAt, isNull);
      expect(row.authoredDateSource, noAuthoredDate);
      // The device stamps its own clock in its own fields, which is a different
      // claim, and the two must not be confused by a reader looking later.
      expect(row.article.createdAt, now);
      expect(row.article.updatedAt, now);
    });

    test('a date that cannot be read is reported, not guessed', () {
      // The file *has* a modification time here, and it must not be used: an
      // unreadable `date:` is a claim the app could not honour, and quietly
      // substituting the clock would turn "I could not read your date" into a
      // publication date the author never wrote - in the exact field this whole
      // slice exists to fill honestly.
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: unparseableDate, modifiedAt: mtime)],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.authoredAt, isNull, reason: '说过的日期读不出来，就不能拿 mtime 顶上');
      expect(row.authoredDateSource, noAuthoredDate);
      expect(
        row.notes.map((note) => note.code),
        contains(ConversionNoteCode.dateIgnored),
      );
    });

    test('this app own export round-trips its date through authored_at', () {
      final authored = DateTime.utc(2023, 7, 8, 9, 30);
      final article = LocalArticle(
        id: LocalArticleIds.fromDigest('x'),
        title: '带日期的一篇',
        body: '正文',
        tags: const ['原创'],
        createdAt: now,
        updatedAt: now,
        authoredAt: authored,
      );
      final text = LocalArticleCodec.encodeMarkdown(article);
      final read = readMarkdownImportBatch(
        files: [file('export.md', text: text, noClock: true)],
        now: now,
      );
      expect(read.articles.single.article.authoredAt, authored);
      expect(
        read.articles.single.authoredDateSource,
        LocalArticleAuthoredDateSource.frontMatter,
      );
      // And the id is the digest of *that text*, so the same exported file
      // imported twice lands on one row. It is deliberately not the article's
      // original id: a hand-written article carries a random one, so bringing an
      // export back in is a second row by the same rule that makes an edited file
      // a second row - stated here because it is the consequence a reviewer will
      // ask about.
      expect(read.articles.single.article.id, markdownImportId(text));
      expect(read.articles.single.article.id, isNot(article.id));
      // 导出出去的文件得是个正经文本文件。`body` 现在是 canonical 形式、
      // 不带文件末尾的换行，所以少写那一笔就会导出一个没有结尾换行的 .md：
      // git/vim 会警告，而 vault 编辑器一保存就自己补上——补上之后 id 不变
      // （同一个 canonical），但作者看见的是「我没动过它，它却变了」。
      expect(text.endsWith('\n'), isTrue);
      // 而那个换行确实不算内容：读回来的正文与导出时逐字相同。
      expect(read.articles.single.article.body, article.body);
    });
  });

  group('the tag a file with no tags arrives with', () {
    test('the catch-all, and counted as such', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '# T\n\nx\n')],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.tags, [LocalArticleCodec.fallbackTag]);
      expect(row.usedFallbackTag, isTrue);
    });

    test('a tag the author wrote is kept and not counted as a default', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '---\ntags: ["其他"]\n---\n# T\n\nx\n')],
        now: now,
      );
      final row = reading.articles.single;
      expect(row.article.tags, ['其他']);
      expect(
        row.usedFallbackTag,
        isFalse,
        reason: '作者写了这个标签，和「没写标签」是两件事，汇总不能混为一谈',
      );
    });

    test('front matter tags are kept verbatim', () {
      final reading = readMarkdownImportBatch(
        files: [file('a.md', text: '---\ntags: [city, 随笔]\n---\n# T\n\nx\n')],
        now: now,
      );
      expect(reading.articles.single.article.tags, ['city', '随笔']);
      expect(reading.articles.single.usedFallbackTag, isFalse);
    });
  });

  group('what is not an article is refused by name', () {
    test('an empty file never joins the library', () {
      final reading = readMarkdownImportBatch(
        files: [
          file('empty.md', text: ''),
          file('ok.md', text: '# T\n\nx\n'),
        ],
        now: now,
      );
      expect(reading.articles, hasLength(1));
      expect(reading.refusals.single.fileName, 'empty.md');
      expect(reading.refusals.single.issue, refusedNoContent);
    });

    test('what the platform could not read stays in the same list', () {
      final reading = readMarkdownImportBatch(
        files: [file('ok.md', text: '# T\n\nx\n')],
        now: now,
        unread: const [
          LocalArticleMarkdownRefusal(
            fileName: 'spec.docx',
            issue: LocalArticleMarkdownIssue.wordDocument,
          ),
        ],
      );
      expect(reading.refusals.single.fileName, 'spec.docx');
      expect(reading.articles, hasLength(1));
    });
  });

  group('the counts a sheet prints', () {
    test('they cover only the rows that will really be written', () {
      final reading = readMarkdownImportBatch(
        files: [
          file('dated.md', text: '# T\n\nx\n', modifiedAt: mtime),
          file('plain.md', text: '# U\n\ny\n', noClock: true),
          // And no clock on this one either, so the three files differ in exactly
          // one dimension each: dated by the file, undatable, and tagged. A second
          // file dated by the clock would make `datesFromFiles` say 2 for a reason
          // that has nothing to do with what this case is about.
          file(
            'tagged.md',
            text: '---\ntags: [city]\n---\n# V\n\nz\n',
            noClock: true,
          ),
        ],
        now: now,
      );
      final plan = buildLocalArticleMarkdownPlan(reading: reading, current: []);
      expect(plan.toAdd, 3);
      expect(plan.datesFromFiles, 1);
      expect(plan.fallbackTagged, 2);
    });

    test('nothing is counted for a row the library already holds', () {
      final reading = readMarkdownImportBatch(
        files: [file('dated.md', text: '# T\n\nx\n', modifiedAt: mtime)],
        now: now,
      );
      final plan = buildLocalArticleMarkdownPlan(
        reading: reading,
        current: library(reading.articles),
      );
      expect(plan.toAdd, 0);
      expect(plan.datesFromFiles, 0);
      expect(plan.fallbackTagged, 0);
    });
  });
}
