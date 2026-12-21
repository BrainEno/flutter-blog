import 'package:belog/core/config/app_limits.dart';
import 'package:belog/core/storage/app_database.dart';
import 'package:belog/features/local_library/data/local_article_repository_impl.dart';
import 'package:belog/features/local_library/data/sqlite_local_article_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:belog/features/local_library/presentation/local_library_export_sheet.dart';
import 'package:belog/features/local_library/presentation/local_library_markdown_import_sheet.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:belog/router/local_only_router.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/recording_local_exporter.dart';
import '../support/recording_local_importer.dart';
import '../support/settle.dart';

/// The Markdown batch import as the author meets it: a button on the library, a
/// sheet that says what will happen, and the rows that appear - or do not - after
/// the button.
///
/// Only the picker is fake. The reader, the digest, the plan, the repository and
/// SQLite are what the app uses, because the property worth testing is the whole
/// chain: that pressing the same files in twice leaves one copy of each, that a
/// date read out of a file arrives in the column the model reads back, and that
/// nothing is written before the author agrees.
/// Front matter this app must read and must not guess at.
const datedZh = '---\ndate: "2021-05-04T00:00:00Z"\n---\n# 有日期\n\nx\n';
const taggedZh = '---\ntags: [city]\n---\n# 有标签\n\ny\n';

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final fileClock = DateTime.utc(2024, 3, 1, 12);

  late AppDatabase database;
  late LocalArticleRepository repository;
  late RecordingLocalMarkdownImporter markdownImporter;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalArticleRepositoryImpl(SqliteLocalArticleStore(database));
    markdownImporter = RecordingLocalMarkdownImporter(cancelled: true);
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pumpLibrary(WidgetTester tester) async {
    final router = createLocalOnlyRouter(
      repository: () => repository,
      exporter: () => RecordingLocalArticleExporter(),
      importer: () => RecordingLocalArticleImporter(cancelled: true),
      markdownImporter: () => markdownImporter,
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await settle(tester);
  }

  /// A picked file. The clock defaults to [fileClock]; a file the platform cannot
  /// date asks for [noClock], because `modifiedAt: null` in an optional named
  /// parameter means "not stated" as much as "no clock", and the default below reads
  /// the two as one. That is exactly the bug the date case exists to keep out.
  LocalArticleMarkdownFile note(
    String name, {
    String? body,
    DateTime? modifiedAt,
    bool noClock = false,
  }) => LocalArticleMarkdownFile(
    name: '$name.md',
    text: body ?? '# $name\n\n正文 about $name\n',
    modifiedAt: noClock ? null : (modifiedAt ?? fileClock),
  );

  Future<List<LocalArticle>> rows(WidgetTester tester) async {
    final result = await tester.runAsync(() => repository.list());
    return result!.fold((failure) => fail(failure.message), (list) => list);
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey('local-library-import-markdown')),
    );
    await settle(tester);
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey('local-markdown-import-confirm')),
    );
    await settle(tester);
  }

  Finder notice(String message) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(message));

  testWidgets('the sheet says what will happen before anything happens', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [note('第一篇'), note('第二篇')],
    );
    await pumpLibrary(tester);

    await openSheet(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsOneWidget);
    expect(find.text(zh.localMarkdownImportAdds(2)), findsOneWidget);
    expect(find.text(zh.localMarkdownImportAlreadyHere(0)), findsOneWidget);
    // Both files were dated by their own clocks and neither said a date, so the
    // sheet has to count them: this line is the only place the number the plan
    // carries reaches the screen.
    expect(find.text(zh.localMarkdownImportDateNote(2)), findsOneWidget);
    // The standing consequence of content identity is on the sheet, not in a
    // log: after the write there is nothing to undo.
    expect(find.text(zh.localMarkdownImportEditedNote), findsOneWidget);
    expect(await rows(tester), isEmpty);

    await confirm(tester);
    final written = await rows(tester);
    expect(written, hasLength(2));
    expect(find.text('第一篇'), findsOneWidget);
    expect(notice(zh.localMarkdownImportDone(2)), findsOneWidget);
  });

  testWidgets('cancelling the sheet writes nothing', (tester) async {
    markdownImporter = RecordingLocalMarkdownImporter(files: [note('稿子')]);
    await pumpLibrary(tester);
    await openSheet(tester);
    await tester.tap(
      find.byKey(const ValueKey('local-markdown-import-cancel')),
    );
    await settle(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsNothing);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('a picker that answers nothing opens no sheet and writes nothing', (
    tester,
  ) async {
    // The author closed the file list without choosing. Nothing was decided, so
    // nothing may be said about a decision - and the button has to still be there,
    // because an import that consumed the tap is an import they now think failed.
    //
    // This is a separate case rather than a second half of the one above: the page
    // resolves its ports when the route builds it, so reassigning `markdownImporter`
    // after `pumpLibrary` is a silent no-op and the previous case's files would
    // answer the next tap.
    markdownImporter = RecordingLocalMarkdownImporter(cancelled: true);
    await pumpLibrary(tester);
    await openSheet(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(await rows(tester), isEmpty);
    expect(
      find.byKey(const ValueKey('local-library-import-markdown')),
      findsOneWidget,
    );
  });

  testWidgets('the same files again report already-here and never open a sheet', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [note('第一篇'), note('第二篇')],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    await confirm(tester);
    expect(await rows(tester), hasLength(2));

    // Same content, different file names and a later clock: identity is the text,
    // so this is the same library, and the second press must not double it.
    //
    // `files` is set on the same fake rather than building a new importer: the page
    // resolved its ports when the route built, so a reassignment here would be a
    // silent no-op - the tap below would ask the importer above, which answers the
    // files it already answered, and this case would pass while saying nothing about
    // a renamed file.
    markdownImporter.files = [
      note('第一篇', modifiedAt: fileClock.add(const Duration(days: 400))),
      LocalArticleMarkdownFile(
        name: 'vault-2/第一篇.md',
        text: '# 第一篇\n\n正文 about 第一篇\n',
      ),
    ];
    await openSheet(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsNothing);
    expect(notice(zh.localImportNothingToWrite), findsOneWidget);
    expect(await rows(tester), hasLength(2));
  });

  testWidgets('a re-import that only gained a blank line adds no row', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [note('同一篇', body: '# 同一篇\n\n正文\n')],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    await confirm(tester);
    final afterFirst = await rows(tester);
    expect(afterFirst, hasLength(1));

    // The same note, saved by an editor that put a blank line at the end of it.
    // Nothing here needs to be written, so the second press must not even open a
    // sheet - and the row must come back byte-identical, `revision` included.
    //
    // That last pair is the point. The id digests the trimmed text, so this file
    // names the row already in the library; had the decoder stored the untrimmed
    // text as the body, the plan would have found the same id disagreeing with the
    // article in it and refused the row as a *collision* - telling the author their
    // unchanged note clashed with itself, and leaving the note un-importable until
    // they deleted the row by hand.
    markdownImporter.files = [note('同一篇', body: '# 同一篇\n\n正文\n\n  \n')];
    await openSheet(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsNothing);
    expect(notice(zh.localImportNothingToWrite), findsOneWidget);

    final afterSecond = await rows(tester);
    expect(afterSecond, hasLength(1));
    expect(afterSecond.single.id, afterFirst.single.id);
    expect(afterSecond.single.body, afterFirst.single.body);
    expect(
      afterSecond.single.revision,
      afterFirst.single.revision,
      reason: '什么都没改，revision 就不该动',
    );
  });

  testWidgets('a hard break is a second row, and the first one survives', (
    tester,
  ) async {
    // The other half of the same policy, end to end: two trailing spaces before a
    // line are content, so re-saving the note with one is an edited file - a new row
    // by the importer's rule, and the older row still there because nothing in this
    // import deletes or replaces anything.
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [note('硬换行', body: '# 硬换行\n\n第一行\n第二行\n')],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    await confirm(tester);
    final before = await rows(tester);

    markdownImporter.files = [note('硬换行', body: '# 硬换行\n\n第一行  \n第二行\n')];
    await openSheet(tester);
    expect(find.text(zh.localMarkdownImportTitle), findsOneWidget);
    expect(find.text(zh.localMarkdownImportAdds(1)), findsOneWidget);
    expect(find.text(zh.localMarkdownImportAlreadyHere(0)), findsOneWidget);
    await confirm(tester);

    final after = await rows(tester);
    expect(after, hasLength(2));
    expect(
      after.where((row) => row.id == before.single.id),
      hasLength(1),
      reason: '旧的那篇必须还在，还是同一行',
    );
    final added = after.where((row) => row.id != before.single.id).single;
    expect(
      added.body,
      endsWith('第一行  \n第二行'),
      reason:
          '行内那两个空格是作者写的换行，原样留着；'
          '文件末尾那个换行不是内容，canonical 形式已经把它去掉',
    );
  });

  testWidgets('a date read from the file arrives in the row, not the clock', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [
        note('有日期', body: datedZh),
        note('没日期', body: '# 没日期\n\ny\n', noClock: true),
      ],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    // `0` is not a number this sheet prints, so asking for its absence would prove
    // nothing; the meaningful absence is the count the fallback *would* have said.
    expect(find.text(zh.localMarkdownImportDateNote(1)), findsNothing);
    await confirm(tester);

    final stored = await rows(tester);
    final dated = stored.firstWhere((row) => row.title == '有日期');
    final plain = stored.firstWhere((row) => row.title == '没日期');
    expect(dated.authoredAt, DateTime.utc(2021, 5, 4));
    // No front matter and no readable clock means no date - and the row keeps
    // saying so after the round trip through SQLite, which is where a default of
    // "today" or "1970" would have been written into the author's library.
    expect(plain.authoredAt, isNull);
    expect(plain.createdAt, isNot(plain.authoredAt));
  });

  testWidgets(
    'a tag-less file lands in the catch-all and the sheet counts it',
    (tester) async {
      markdownImporter = RecordingLocalMarkdownImporter(
        files: [
          note('无标签'),
          note('有标签', body: taggedZh),
        ],
      );
      await pumpLibrary(tester);
      await openSheet(tester);
      expect(
        find.text(zh.localMarkdownImportTagNote(1, zh.tagOther)),
        findsOneWidget,
      );
      await confirm(tester);
      final stored = await rows(tester);
      expect(stored.firstWhere((row) => row.title == '无标签').tags, [
        LocalArticleCodec.fallbackTag,
      ]);
    },
  );

  testWidgets('one unreadable file is named and the rest still come in', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: [note('能读的')],
      refusals: const [
        LocalArticleMarkdownRefusal(
          fileName: '合同.docx',
          issue: LocalArticleMarkdownIssue.wordDocument,
        ),
      ],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    expect(
      find.text(
        localMarkdownRefusalLine(
          zh,
          const LocalArticleMarkdownRefusal(
            fileName: '合同.docx',
            issue: LocalArticleMarkdownIssue.wordDocument,
          ),
        ),
      ),
      findsOneWidget,
    );
    await confirm(tester);
    expect(await rows(tester), hasLength(1));
  });

  testWidgets('every file refused is reported as refused, not as already here', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      files: const [LocalArticleMarkdownFile(name: 'empty.md', text: '')],
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    // No sheet: there is nothing to confirm, and a confirm button whose two
    // choices both write nothing is a lie about what the author is agreeing to.
    expect(find.text(zh.localMarkdownImportTitle), findsNothing);
    expect(notice(zh.localMarkdownImportRefused(1)), findsOneWidget);
    expect(find.text(zh.localImportNothingToWrite), findsNothing);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('a batch over the file cap is refused before anything is read', (
    tester,
  ) async {
    markdownImporter = RecordingLocalMarkdownImporter(
      failWith: LocalArticleMarkdownBatchLimit(
        LocalArticleMarkdownIssue.tooManyFiles,
        fileCount: AppLimits.markdownImportMaxFiles + 1,
        totalBytes: 0,
      ),
    );
    await pumpLibrary(tester);
    await openSheet(tester);
    expect(notice(zh.localMarkdownIssueTooManyFiles), findsOneWidget);
    expect(await rows(tester), isEmpty);
  });

  testWidgets('the read-direction notes finally have wording', (tester) async {
    // These three codes used to answer null on the promise that the day a
    // Markdown reader lands, the wording arrives with it. That day is this one.
    for (final code in [
      ConversionNoteCode.titleInferred,
      ConversionNoteCode.unknownKey,
      ConversionNoteCode.dateIgnored,
    ]) {
      expect(
        localArticleConversionNote(zh, code).trim(),
        isNotEmpty,
        reason: '${code.name} 现在有读者了，没有文案就只剩一个 code',
      );
    }
  });
}
