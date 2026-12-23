import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_document_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

LocalArticle _makeArticle({
  String title = '无浪潮随笔',
  String body = '',
  String summary = '',
}) {
  final ts = DateTime.utc(2026, 12, 20);
  return LocalArticle(
    id: 'doc-1',
    title: title,
    body: body,
    summary: summary,
    createdAt: ts,
    updatedAt: ts,
  );
}

void main() {
  group('LocalDocumentAnalyzer.computeStats', () {
    test('returns all zeros for empty markdown', () {
      final stats = LocalDocumentAnalyzer.computeStats('');
      expect(stats.isEmpty, isTrue);
      expect(stats.totalWordUnits, 0);
      expect(stats.estimatedReadingMinutes, 0);
      expect(stats.paragraphCount, 0);
      expect(stats.headingCount, 0);
    });

    test('accurately counts mixed CJK characters and Latin words', () {
      const md = '''
## 序言 Preface

这是一篇关于 No Wave 文学与实验艺术的随笔。

> 引用一段 Samuel Beckett 的话。

- 条目一 item one
- 条目二 item two

```dart
void main() {}
```

![封面图](https://example.com/cover.png)
查看 [官方网站](https://example.com/docs) 获取更多信息。
''';

      final stats = LocalDocumentAnalyzer.computeStats(md);
      expect(stats.headingCount, 1);
      expect(stats.quoteBlockCount, 1);
      expect(stats.listItemCount, 2);
      expect(stats.codeBlockCount, 1);
      expect(stats.imageCount, 1);
      expect(stats.linkCount, 1);
      expect(stats.cjkCharacters, greaterThan(25));
      expect(stats.latinWords, greaterThan(5));
      expect(stats.totalWordUnits, stats.cjkCharacters + stats.latinWords);
      expect(stats.estimatedReadingMinutes, 1);
    });

    test('scales reading time proportionally for long literary essays', () {
      // 1260 CJK chars at 420 cpm => exactly 3 minutes.
      final body = '文' * 1260;
      final stats = LocalDocumentAnalyzer.computeStats(body);
      expect(stats.cjkCharacters, 1260);
      expect(stats.latinWords, 0);
      expect(stats.estimatedReadingMinutes, 3);
    });

    test('respects custom ReadingSpeedProfile', () {
      final body = List.filled(400, 'word').join(' ');
      final stats = LocalDocumentAnalyzer.computeStats(
        body,
        readingSpeed: const ReadingSpeedProfile(
          cjkCharsPerMinute: 400,
          latinWordsPerMinute: 100,
        ),
      );
      expect(stats.latinWords, 400);
      expect(stats.estimatedReadingMinutes, 4);
    });
  });

  group('LocalDocumentAnalyzer.extractOutline', () {
    test('returns empty outline when there are no headings', () {
      final outline = LocalDocumentAnalyzer.extractOutline('Just a paragraph.');
      expect(outline.isEmpty, isTrue);
      expect(outline.flat, isEmpty);
      expect(outline.roots, isEmpty);
    });

    test(
      'builds nested heading tree and ignores headings inside fenced code',
      () {
        const md = '''
## 第一章
正文段落

### 第一节
内容

```markdown
## 这不是标题
### 也不是
```

### 第二节
内容

## 第二章
收尾
''';

        final outline = LocalDocumentAnalyzer.extractOutline(md);
        expect(outline.flat, hasLength(4));
        expect(outline.roots, hasLength(2));
        expect(outline.roots[0].title, '第一章');
        expect(outline.roots[0].children, hasLength(2));
        expect(outline.roots[0].children[0].title, '第一节');
        expect(outline.roots[0].children[1].title, '第二节');
        expect(outline.roots[1].title, '第二章');
        expect(outline.roots[1].children, isEmpty);
      },
    );

    test('disambiguates duplicate heading slugs deterministically', () {
      const md = '## Notes\n\n## Notes\n\n### Notes\n';
      final outline = LocalDocumentAnalyzer.extractOutline(md);
      expect(outline.flat.map((n) => n.slug), ['notes', 'notes-2', 'notes-3']);
    });

    test('records exact 1-based line numbers and character offsets', () {
      const md = 'Intro\n\n## Alpha\nBody\n### Beta';
      final outline = LocalDocumentAnalyzer.extractOutline(md);
      expect(outline.flat[0].lineNumber, 3);
      expect(
        md.substring(outline.flat[0].characterOffset),
        startsWith('## Alpha'),
      );
      expect(outline.flat[1].lineNumber, 5);
      expect(
        md.substring(outline.flat[1].characterOffset),
        startsWith('### Beta'),
      );
    });
  });

  group('LocalDocumentAnalyzer.checkReadiness', () {
    test('reports clean article as publish-ready with zero issues', () {
      final article = _makeArticle(
        title: 'Valid Essay',
        summary: 'A concise literary summary.',
        body:
            '## Section One\n\nA well-formed paragraph with [link](https://example.com).',
      );
      final report = LocalDocumentAnalyzer.checkReadiness(article);
      expect(report.isPublishReady, isTrue);
      expect(report.issues, isEmpty);
    });

    test(
      'flags missing title, empty body, and oversized summary as errors',
      () {
        final article = _makeArticle(
          title: '   ',
          body: '\n  \n',
          summary: 'x' * (AppLimits.articleSummaryMaxLength + 1),
        );
        final report = LocalDocumentAnalyzer.checkReadiness(article);
        expect(report.isPublishReady, isFalse);
        expect(report.errorCount, 3);
        expect(
          report.issues.map((i) => i.code),
          containsAll([
            ReadinessIssueCode.missingTitle,
            ReadinessIssueCode.emptyBody,
            ReadinessIssueCode.summaryTooLong,
          ]),
        );
      },
    );

    test('flags unclosed code fence as error', () {
      final article = _makeArticle(body: '## Code\n\n```dart\nfinal x = 1;\n');
      final report = LocalDocumentAnalyzer.checkReadiness(article);
      expect(report.isPublishReady, isFalse);
      expect(
        report.issues.any(
          (i) => i.code == ReadinessIssueCode.unclosedCodeFence,
        ),
        isTrue,
      );
    });

    test(
      'flags skipped heading levels, unsafe URLs, empty destinations, and missing alt text',
      () {
        final article = _makeArticle(
          body: '''
## Intro

#### Skipped H3

Here is [bad](javascript:alert(1)) and [cred](https://user:pass@example.com) and [empty]().
![](https://example.com/photo.jpg)
''',
        );
        final report = LocalDocumentAnalyzer.checkReadiness(article);
        expect(report.isPublishReady, isTrue); // warnings & infos do not block
        expect(
          report.issues.map((i) => i.code),
          containsAll([
            ReadinessIssueCode.skippedHeadingLevel,
            ReadinessIssueCode.unsafeOrMalformedUrl,
            ReadinessIssueCode.emptyLinkDestination,
            ReadinessIssueCode.missingImageAltText,
          ]),
        );
      },
    );

    test(
      'flags oversized block exceeding AppLimits.articleBlockMaxTextLength',
      () {
        final article = _makeArticle(
          body: 'a' * (AppLimits.articleBlockMaxTextLength + 10),
        );
        final report = LocalDocumentAnalyzer.checkReadiness(article);
        expect(report.isPublishReady, isFalse);
        expect(
          report.issues.any((i) => i.code == ReadinessIssueCode.oversizedBlock),
          isTrue,
        );
      },
    );

    test('analyzeArticle bundles stats, outline, and readiness together', () {
      final article = _makeArticle(
        title: 'Complete Piece',
        body: '## Part One\n\nParagraph text.\n\n## Part One\n\nMore text.',
      );
      final analysis = LocalDocumentAnalyzer.analyzeArticle(article);
      expect(analysis.stats.headingCount, 2);
      expect(analysis.outline.flat, hasLength(2));
      expect(analysis.readiness.isPublishReady, isTrue);
      expect(
        analysis.readiness.issues.any(
          (i) => i.code == ReadinessIssueCode.duplicateHeadingTitle,
        ),
        isTrue,
      );
    });
  });
}
