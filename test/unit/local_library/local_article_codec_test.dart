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
    test('round-trips every field losslessly', () {
      final articles = [_article(), _article(id: 'local:ff', folder: null)];
      final text = LocalArticleCodec.encodeBackup(articles, _now);
      final decoded = LocalArticleCodec.decodeBackup(text);
      expect(decoded, articles);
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
