import 'dart:convert';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 29, 8, 30);

LocalArticle _article({
  String id = 'local:0a1b',
  String title = '第一篇',
  String body = '正文 with *emphasis*\n\n- item',
  String summary = '摘要',
  List<String> tags = const ['旅行', 'a"b'],
  String? folder = 'essays/2026',
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  summary: summary,
  tags: tags,
  folder: folder,
  createdAt: _now,
  updatedAt: _now.add(const Duration(minutes: 5)),
  revision: 3,
);

void main() {
  group('JSON backup', () {
    test('the digest is the published FNV-1a value', () {
      // 钉住的是「算法就是 fnv1a32」这句话：另一个实现算出同样的值没问题，
      // 算出不同的值会让旧文件在新版本里被当成损坏。这些数来自参考实现。
      expect(LocalArticleCodec.backupChecksumAlgorithm, 'fnv1a32');
      expect(LocalArticleCodec.backupDigest(''), '811c9dc5');
      expect(LocalArticleCodec.backupDigest('a'), 'e40c292c');
      expect(LocalArticleCodec.backupDigest('foobar'), 'bf9cf968');
    });

    test('round-trips every field losslessly', () {
      final articles = [_article(), _article(id: 'local:ff', folder: null)];
      final text = LocalArticleCodec.encodeBackup(articles, _now);
      final decoded = LocalArticleCodec.decodeBackup(text);
      expect(decoded.articles, articles);
      expect(decoded.version, LocalArticleCodec.backupVersion);
      // 新写的文件必须是「验过」的，而不是「没有校验和所以懒得看」。
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
    });

    test('an empty library still carries a checksum', () {
      final decoded = LocalArticleCodec.decodeBackup(
        LocalArticleCodec.encodeBackup(const [], _now),
      );
      expect(decoded.articles, isEmpty);
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
    });

    test('the authored date round-trips', () {
      final original = _article().copyWith(
        authoredAt: DateTime.utc(2023, 7, 8, 9, 30),
      );
      final decoded = LocalArticleCodec.decodeBackup(
        LocalArticleCodec.encodeBackup([original], _now),
      );
      expect(decoded.articles.single.authoredAt, original.authoredAt);
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
    });

    test('a v2 file still verifies, because its digest never saw the new field', () {
      // The claim this whole case exists to keep: bumping `backupVersion` to add
      // `authoredAt` must not turn a file someone already has on their disk into
      // "edited or truncated". A version-2 digest covers the version-2 shape, so
      // an old file is still a whole old file - and its articles arrive with no
      // date, which is the truth about a file written before the app kept one.
      final articles = [
        _article().copyWith(authoredAt: DateTime.utc(2022, 1, 2, 3, 4)),
      ];
      final canonical = LocalArticleCodec.canonicalBackupArticles(
        articles,
        version: 2,
      );
      expect(
        canonical,
        isNot(contains('authoredAt')),
        reason: 'v2 的校验输入里不能有这个字段',
      );
      expect(
        LocalArticleCodec.canonicalBackupArticles(articles),
        contains('authoredAt'),
        reason: '当前版本必须写它，否则导出的库会丢日期',
      );
      final text = jsonEncode({
        'format': LocalArticleCodec.backupFormat,
        'version': 2,
        'exportedAt': _now.toIso8601String(),
        'checksum':
            '${LocalArticleCodec.backupChecksumAlgorithm}:'
            '${LocalArticleCodec.backupDigest(canonical)}',
        'articles': jsonDecode(canonical),
      });
      final decoded = LocalArticleCodec.decodeBackup(text);
      expect(decoded.version, 2);
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
      expect(decoded.articles.single.authoredAt, isNull);
      expect(decoded.articles.single.title, articles.single.title);
    });

    test('a newer file is refused by version, not accused of corruption', () {
      // The downgrade half of the same change: an old build reading a v3 file
      // must say "written by a newer version", because answering "it was edited"
      // would send the author to fix a file that is fine.
      expect(
        () => LocalArticleCodec.decodeBackup(
          jsonEncode({
            'format': LocalArticleCodec.backupFormat,
            'version': LocalArticleCodec.backupVersion + 1,
            'exportedAt': _now.toIso8601String(),
            'checksum': 'fnv1a32:00000000',
            'articles': <Object>[],
          }),
        ),
        throwsA(
          predicate(
            (Object error) =>
                error is LocalArticleFormatException &&
                error.issue == LocalArticleFormatIssue.newerVersion,
          ),
        ),
      );
    });

    test('one edited byte refuses the whole file', () {
      final written = LocalArticleCodec.encodeBackup([_article()], _now);
      final edited = written.replaceFirst('第一篇', '改过的');
      expect(
        () => LocalArticleCodec.decodeBackup(edited),
        throwsA(
          isA<LocalArticleFormatException>().having(
            (e) => e.message,
            'message',
            contains('checksum'),
          ),
        ),
      );
    });

    test('the checksum covers the articles, not the export timestamp', () {
      // 说清楚边界：时间戳不是内容，改它不影响任何一行要写进库的东西；
      // 「文件被改过」这句话必须只在内容被改过时才说。
      final written = LocalArticleCodec.encodeBackup([_article()], _now);
      // 匹配模式而不是字面量：换掉 fixture 的时间基准（或换一个时区）就会让字面量
      // 对不上，那等于这条测试什么都不改却照样通过。替换串里不用 `$1`：紧跟数字的
      // `$` 会被当成组号，读到的是「第 12020 组」而不是「第 1 组后面接文本」。
      final shifted = written.replaceFirst(
        RegExp('"exportedAt": "[^"]*"'),
        '"exportedAt": "2020-01-01T00:00:00.000Z"',
      );
      final decoded = LocalArticleCodec.decodeBackup(shifted);
      expect(decoded.checksumState, LocalArticleBackupChecksum.verified);
      expect(decoded.articles.single.title, '第一篇');
    });

    test('a v1 file imports, but says it is unproven', () {
      // 「没有校验和」不是故障：那时还没有这个字段。它是一句必须说出来的保留。
      final written = LocalArticleCodec.encodeBackup([_article()], _now);
      final unsigned = written
          .replaceFirst(RegExp(r'"checksum": "[^"]*",\s*'), '')
          .replaceFirst(
            '"version": ${LocalArticleCodec.backupVersion}',
            '"version": 1',
          );
      final decoded = LocalArticleCodec.decodeBackup(unsigned);
      expect(decoded.version, 1);
      expect(decoded.checksumState, LocalArticleBackupChecksum.absent);
      expect(decoded.articles.single.title, '第一篇');
    });

    test('an unknown checksum algorithm is refused, not guessed', () {
      // 字面量是有意的：另一家写备份的软件不会带上这个常量，而这一题问的正是
      // 「读到不认识的前缀时，是猜还是拒绝」。
      final written = LocalArticleCodec.encodeBackup([_article()], _now);
      final foreign = written.replaceFirst(
        '"checksum": "fnv1a32:',
        '"checksum": "sha256:',
      );
      expect(
        () => LocalArticleCodec.decodeBackup(foreign),
        throwsA(
          isA<LocalArticleFormatException>().having(
            (e) => e.message,
            'message',
            contains('not understood'),
          ),
        ),
      );
    });

    test('rejects a file that is not a Local library backup', () {
      expect(
        () => LocalArticleCodec.decodeBackup('{"format":"other","version":1}'),
        throwsA(isA<LocalArticleFormatException>()),
      );
    });

    test('rejects a backup written by a newer version', () {
      expect(
        () => LocalArticleCodec.decodeBackup(
          '{"format":"belog-local-library","version":99,"articles":[]}',
        ),
        throwsA(
          isA<LocalArticleFormatException>().having(
            (e) => e.message,
            'message',
            contains('newer'),
          ),
        ),
      );
    });

    test('rejects the whole file when one row is malformed', () {
      final good = LocalArticleCodec.encodeBackup([_article()], _now);
      final broken = good.replaceFirst('"tags": [', '"tags": "oops", "x": [');
      expect(
        () => LocalArticleCodec.decodeBackup(broken),
        throwsA(isA<LocalArticleFormatException>()),
      );
    });

    test('rejects duplicate ids instead of keeping one silently', () {
      final text = LocalArticleCodec.encodeBackup([
        _article(),
        _article(title: 'copy'),
      ], _now);
      expect(
        () => LocalArticleCodec.decodeBackup(text),
        throwsA(
          isA<LocalArticleFormatException>().having(
            (e) => e.message,
            'message',
            contains('duplicate'),
          ),
        ),
      );
    });

    test(
      'rejects a non-Local id so no-wave slugs cannot be imported as Local',
      () {
        final text = LocalArticleCodec.encodeBackup([
          _article(id: 'local:x'),
        ], _now).replaceFirst('local:x', 'my-slug');
        expect(
          () => LocalArticleCodec.decodeBackup(text),
          throwsA(isA<LocalArticleFormatException>()),
        );
      },
    );

    test('rejects invalid JSON', () {
      expect(
        () => LocalArticleCodec.decodeBackup('{not json'),
        throwsA(isA<LocalArticleFormatException>()),
      );
    });
  });

  group('Markdown', () {
    test('front matter carries title, summary, tags and folder', () {
      final original = _article();
      final text = LocalArticleCodec.encodeMarkdown(original);
      final result = LocalArticleCodec.decodeMarkdown(
        text,
        newId: 'local:new',
        now: _now,
      );
      expect(result.notes, isEmpty);
      final read = result.value;
      expect(read.id, 'local:new');
      expect(read.title, original.title);
      expect(read.summary, original.summary);
      expect(read.tags, original.tags);
      expect(read.folder, original.folder);
      expect(read.body, original.body);
    });

    test(
      'a file without front matter takes its title from the first heading',
      () {
        final result = LocalArticleCodec.decodeMarkdown(
          '# 标题\n\n段落',
          newId: 'local:n',
          now: _now,
        );
        expect(result.value.title, '标题');
        expect(result.value.body, '# 标题\n\n段落');
        expect(result.notes.single.code, ConversionNoteCode.titleInferred);
      },
    );

    test('an unknown front-matter key is reported, not silently kept', () {
      final result = LocalArticleCodec.decodeMarkdown(
        '---\ntitle: "T"\ncover: x.png\n---\nbody',
        newId: 'local:n',
        now: _now,
      );
      expect(result.value.title, 'T');
      expect(result.notes.single.code, ConversionNoteCode.unknownKey);
      expect(result.notes.single.detail, contains('cover'));
    });

    test('a byte-order mark does not eat the front matter', () {
      // A Windows author's file starts with U+FEFF. Without stripping it the
      // first line is not `---`, so the whole metadata block would arrive as
      // body text - and the importer's id is a digest of this text, so one
      // article would also become two rows.
      final result = LocalArticleCodec.decodeMarkdown(
        '\uFEFF---\ntitle: "T"\n---\nbody',
        newId: 'local:n',
        now: _now,
      );
      expect(result.value.title, 'T');
      expect(result.value.body, 'body');
    });

    test('the authored date is written and read back under its own key', () {
      final authored = DateTime.utc(2019, 11, 30, 8, 15);
      final text = LocalArticleCodec.encodeMarkdown(
        _article().copyWith(authoredAt: authored),
      );
      expect(text, contains('authored_at:'));
      final read = LocalArticleCodec.decodeMarkdown(
        text,
        newId: 'local:n',
        now: _now,
      );
      expect(read.value.authoredAt, authored);
      expect(read.notes, isEmpty);
    });

    test('a file with no tags lands in the catch-all', () {
      final read = LocalArticleCodec.decodeMarkdown(
        '# 标题\n\n段落',
        newId: 'local:n',
        now: _now,
      );
      expect(read.value.tags, [LocalArticleCodec.fallbackTag]);
    });

    test('CRLF line endings are normalised', () {
      final result = LocalArticleCodec.decodeMarkdown(
        '---\r\ntitle: "T"\r\n---\r\nline1\r\nline2',
        newId: 'local:n',
        now: _now,
      );
      expect(result.value.body, 'line1\nline2');
    });
  });

  group('plain text', () {
    test('export reports dropped metadata and flattened Markdown', () {
      final result = LocalArticleCodec.encodeText(_article());
      expect(result.value, startsWith('第一篇\n\n'));
      final codes = result.notes.map((n) => n.code).toSet();
      expect(
        codes,
        containsAll([
          ConversionNoteCode.metadataDropped,
          ConversionNoteCode.formatFlattened,
        ]),
      );
    });

    test('a plain body with no tags or Markdown reports nothing', () {
      final result = LocalArticleCodec.encodeText(
        _article(body: 'plain', tags: const [], summary: '', folder: null),
      );
      expect(result.notes, isEmpty);
    });

    test('import takes the first non-empty line as the title', () {
      final result = LocalArticleCodec.decodeText(
        '\n\n  Title  \n\nbody line',
        newId: 'local:t',
        now: _now,
      );
      expect(result.value.title, 'Title');
      expect(result.value.body, 'body line');
    });

    test('an empty file imports as an empty article, not a crash', () {
      final result = LocalArticleCodec.decodeText(
        '   \n  ',
        newId: 'local:t',
        now: _now,
      );
      expect(result.value.title, '');
      expect(result.value.body, '');
    });
  });

  test('LocalArticleIds refuses to mint an id outside the namespace', () {
    expect(LocalArticleIds.fromRandomHex('0a'), 'local:0a');
    expect(LocalArticleIds.isLocalId('my-slug'), isFalse);
    expect(() => LocalArticleIds.fromRandomHex('XYZ'), throwsArgumentError);
  });
}
