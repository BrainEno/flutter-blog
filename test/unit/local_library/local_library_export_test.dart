import 'dart:convert';
import 'dart:io';

import 'package:belog/features/local_library/data/local_library_export.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

/// A local wall clock: the file name is stamped in the author's time, so the
/// fixture builds a local `DateTime` rather than a UTC one.
final _now = DateTime(2026, 11, 30, 7, 5, 2);

/// The instant the rows carry, in UTC.
///
/// Not a nitpick: `DateTime.==` holds only when both sides are UTC *or* both are
/// local (same instant, different `isUtc` → not equal), and the codec normalizes
/// every timestamp to UTC on the way out. A fixture in local time would therefore
/// make the round-trip test below fail for a reason that has nothing to do with
/// the export - which is also the trap an importer must not fall into when it
/// compares a stored row with a file's row.
final _stored = DateTime.utc(2026, 11, 30, 7, 5, 2);

LocalArticle _article({
  String id = 'local:0123456789abcdef',
  String title = '离线写的稿子',
  String body = '正文一段。',
  List<String> tags = const [],
  String summary = '',
  String? folder,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  tags: tags,
  summary: summary,
  folder: folder,
  createdAt: _stored,
  updatedAt: _stored,
);

/// A deterministic clock, shared with the exporter the way
/// `DiagnosticsFileExporter` shares one.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

void main() {
  group('buildLocalLibraryExport', () {
    test('the backup file is one this app can read back', () {
      final articles = [
        _article(),
        _article(
          id: 'local:feed000000000001',
          title: '带标签的',
          tags: const ['随笔', '旧稿'],
          summary: '一句摘要',
          folder: 'essays/2026',
        ),
      ];

      final file = buildLocalLibraryExport(
        articles: articles,
        format: LocalLibraryExportFormat.backup,
        now: _now,
      );

      final decoded = LocalArticleCodec.decodeBackup(file.text);
      expect(
        decoded.articles,
        articles,
        reason: '写出去又读不回来，就不叫备份；round-trip 是这一个格式的全部意义',
      );
      // 刚写出去的文件必须是「已核对」，不是「未经核对」：导出侧与 codec 共用同一个
      // 规范化形式，这里只要不是 verified，就说明两边开始算不一样的东西了。
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
      expect(
        jsonDecode(file.text),
        isA<Map<String, Object?>>()
            .having(
              (m) => m['format'],
              'format',
              LocalArticleCodec.backupFormat,
            )
            .having(
              (m) => m['version'],
              'version',
              LocalArticleCodec.backupVersion,
            ),
      );
    });

    test('the name says the format, the local second and nothing else', () {
      expect(
        buildLocalLibraryExport(
          articles: [_article()],
          format: LocalLibraryExportFormat.backup,
          now: _now,
        ).fileName,
        'belog-local-backup-20261130-070502.json',
      );
      expect(
        buildLocalLibraryExport(
          articles: [_article()],
          format: LocalLibraryExportFormat.markdown,
          now: _now,
        ).fileName,
        'belog-local-markdown-20261130-070502.md',
      );
      expect(
        buildLocalLibraryExport(
          articles: [_article()],
          format: LocalLibraryExportFormat.text,
          now: _now,
        ).fileName,
        'belog-local-text-20261130-070502.txt',
      );
      expect(localExportStamp(_now), '20261130-070502');
    });

    test('markdown writes front matter for the fields an article has', () {
      final file = buildLocalLibraryExport(
        articles: [
          _article(),
          _article(
            id: 'local:feed000000000002',
            tags: const ['随笔'],
            folder: 'essays',
          ),
        ],
        format: LocalLibraryExportFormat.markdown,
        now: _now,
      );

      expect(file.text, contains('title: "离线写的稿子"'));
      expect(file.text, contains('正文一段。'));
      expect(file.text, contains('tags: ["随笔"]'));
      expect(file.text, contains('folder: "essays"'));
      // The first article has no tags, so it must not grow an empty list.
      expect(file.text.split('tags:'), hasLength(2));
      expect(file.notes, isEmpty, reason: 'Markdown 不丢字段，就没有该报的损失');
    });

    test('plain text reports each kind of loss once, not once per article', () {
      final file = buildLocalLibraryExport(
        articles: [
          _article(id: 'local:feed000000000003', tags: const ['随笔']),
          _article(
            id: 'local:feed000000000004',
            title: '有记号的',
            body: '# 一级标题\n\n- 一条',
            summary: '摘要',
          ),
        ],
        format: LocalLibraryExportFormat.text,
        now: _now,
      );

      expect(file.notes.map((note) => note.code), [
        ConversionNoteCode.metadataDropped,
        ConversionNoteCode.formatFlattened,
      ], reason: '两篇都丢了标签，是一件事的两例，不是两个问题');
      expect(file.text, startsWith('离线写的稿子\n\n正文一段。'));
    });

    test('the mime type follows the extension', () {
      expect(localExportMimeType('a.json'), 'application/json');
      expect(localExportMimeType('a.md'), 'text/markdown');
      expect(localExportMimeType('a.txt'), 'text/plain');
    });
  });

  group('LocalLibraryExporter', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('belog-local-export-test-');
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    /// An exporter aimed at [temp], with the share sheet replaced by
    /// [onShare] (or a recorder that keeps what it was handed).
    LocalLibraryExporter exporterFor(
      List<XFile> shared, {
      List<String>? titles,
      Object? shareFailure,
      DateTime? now,
    }) => LocalLibraryExporter(
      temporaryDirectory: () async => temp,
      share: (files, title) async {
        if (shareFailure != null) throw shareFailure;
        shared.addAll(files);
        titles?.add(title);
      },
      clock: _Clock(now ?? _now).call,
    );

    test('writes the file it built and shares exactly that path', () async {
      final shared = <XFile>[];
      final titles = <String>[];
      final articles = [_article(), _article(id: 'local:feed000000000005')];

      final file = await exporterFor(shared, titles: titles).exportLibrary(
        articles: articles,
        format: LocalLibraryExportFormat.backup,
        shareTitle: '本机文章库导出',
      );

      expect(shared, hasLength(1));
      expect(titles.single, '本机文章库导出', reason: '分享面板的标题是作者在自己文件里认文件的依据');
      final written = File(shared.single.path);
      expect(written.existsSync(), isTrue);
      expect(
        written.readAsStringSync(),
        file.text,
        reason: '交给面板的必须就是它建出来的那份内容，不能是第二次编码',
      );
      expect(
        written.parent.path,
        temp.path,
        reason: '落在临时目录：作者留存的副本是面板那头选中的位置',
      );
      expect(shared.single.mimeType, 'application/json');
    });

    test('twelve articles are still one file', () async {
      final shared = <XFile>[];

      await exporterFor(shared).exportLibrary(
        articles: [
          for (var i = 0; i < 12; i++) _article(id: 'local:feed00000000010$i'),
        ],
        format: LocalLibraryExportFormat.markdown,
        shareTitle: 'x',
      );

      // One file is a decision, not an accident: a multi-file share is a
      // promise about every receiving app on every platform, and "it took the
      // first one" would lose the author's work in silence.
      expect(shared, hasLength(1));
      final contents = File(shared.single.path).readAsStringSync();
      expect(
        RegExp(r'^title: ', multiLine: true).allMatches(contents),
        hasLength(12),
        reason: '十二篇都在同一个文件里，每篇一段',
      );
    });

    test('it removes its own earlier exports and nobody else\'s', () async {
      final oursOld = File(
        '${temp.path}/belog-local-backup-20200101-000000.json',
      )..writeAsStringSync('{}');
      final diagnostics = File(
        '${temp.path}/nowave-diagnostics-20200101-000000.txt',
      )..writeAsStringSync('log');
      final otherExport = File('${temp.path}/belog-export-20200101.json')
        ..writeAsStringSync('{}');
      final shared = <XFile>[];

      await exporterFor(shared).exportLibrary(
        articles: [_article()],
        format: LocalLibraryExportFormat.backup,
        shareTitle: 'x',
      );

      expect(oursOld.existsSync(), isFalse);
      expect(diagnostics.existsSync(), isTrue, reason: '别人的临时文件不由这里清');
      expect(otherExport.existsSync(), isTrue);
    });

    test('a share failure reaches the caller', () async {
      final shared = <XFile>[];

      await expectLater(
        exporterFor(
          shared,
          shareFailure: StateError('no share target'),
        ).exportLibrary(
          articles: [_article()],
          format: LocalLibraryExportFormat.backup,
          shareTitle: 'x',
        ),
        throwsA(isA<StateError>()),
      );
      expect(shared, isEmpty);
    });

    test('the clock only ever runs forward through one export', () async {
      // Two exports in the same second would write over each other; the page
      // guards it by disabling the action, and the name is what makes that
      // guard observable rather than folklore.
      final clock = _Clock(_now);
      final shared = <XFile>[];
      final exporter = LocalLibraryExporter(
        temporaryDirectory: () async => temp,
        share: (files, _) async {
          shared.addAll(files);
        },
        clock: clock.call,
      );

      final first = await exporter.exportLibrary(
        articles: [_article()],
        format: LocalLibraryExportFormat.backup,
        shareTitle: 'x',
      );
      clock.now = _now.add(const Duration(seconds: 1));
      final second = await exporter.exportLibrary(
        articles: [_article()],
        format: LocalLibraryExportFormat.backup,
        shareTitle: 'x',
      );

      expect(first.fileName, isNot(second.fileName));
      expect(shared, hasLength(2));
    });
  });

  group('isExportFileName', () {
    test('recognises this feature\'s scratch files only', () {
      for (final name in [
        'belog-local-backup-20261130-070502.json',
        'belog-local-markdown-20261130-070502.md',
        'belog-local-text-20261130-070502.txt',
        'belog-local-docx-20261130-070502.docx',
      ]) {
        expect(
          LocalLibraryExporter.isExportFileName(name),
          isTrue,
          reason: name,
        );
      }
      for (final name in [
        // Another exporter's scratch, in the same directory.
        'nowave-diagnostics-20261130-070502.txt',
        'belog-export-20261130-070502.json',
        // Our prefix, an unknown format: not ours to delete.
        'belog-local-notes-20261130-070502.md',
        // Right prefix, wrong shape: a name and an extension that this feature
        // never pairs together were not written here.
        'belog-local-backup-20261130-070502.docx',
        'belog-local-docx-20261130-070502.json',
        'notes.md',
      ]) {
        expect(
          LocalLibraryExporter.isExportFileName(name),
          isFalse,
          reason: '$name 不是这里写的，就不该被这里删',
        );
      }
    });
  });
}
