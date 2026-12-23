import 'package:belog/features/local_library/domain/local_markdown_linter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LocalMarkdownLinter', () {
    test('returns empty clean report for empty input', () {
      final report = LocalMarkdownLinter.lint('');

      expect(report.issues, isEmpty);
      expect(report.fixedMarkdown, isEmpty);
      expect(report.changedLineCount, 0);
      expect(report.appliedFixCount, 0);
      expect(report.hasErrors, isFalse);
      expect(report.hasWarnings, isFalse);
    });

    test('normalizes CJK-Latin spacing while preserving inline code and URLs', () {
      const input =
          '今天学习Flutter3和Dart语言，参考`Flutter3代码`以及[NoWave官网](https://nowave.app/v2测试)。';

      final report = LocalMarkdownLinter.lint(input);

      expect(
        report.issuesForRule(MarkdownLintRule.cjkLatinSpacing),
        hasLength(1),
      );
      expect(
        report.fixedMarkdown,
        '今天学习 Flutter3 和 Dart 语言，参考`Flutter3代码`以及[NoWave 官网](https://nowave.app/v2测试)。\n',
      );
    });

    test('never mutates content inside fenced code blocks', () {
      const input =
          '#标题\n\n```dart\n// 中文Flutter代码   \n* not a list\n\n\n'
          'final x = 1;\n```\n\n正文Flutter测试\n';

      final report = LocalMarkdownLinter.lint(input);

      expect(report.fixedMarkdown, contains('// 中文Flutter代码   '));
      expect(report.fixedMarkdown, contains('* not a list\n\n\nfinal x = 1;'));
      expect(report.fixedMarkdown, startsWith('# 标题\n'));
      expect(report.fixedMarkdown, contains('正文 Flutter 测试\n'));
    });

    test(
      'normalizes ATX headings, list markers, trailing spaces, and blank lines',
      () {
        const input =
            '##Chapter 1   \n\n\n* First item  \n+ Second item\n- Third item\n';

        final report = LocalMarkdownLinter.lint(input);

        expect(
          report.issuesForRule(MarkdownLintRule.headingSpacing),
          hasLength(1),
        );
        expect(
          report.issuesForRule(MarkdownLintRule.listMarkerConsistency),
          hasLength(2),
        );
        expect(
          report.issuesForRule(MarkdownLintRule.trailingWhitespace),
          hasLength(2),
        );
        expect(
          report.issuesForRule(MarkdownLintRule.consecutiveBlankLines),
          hasLength(1),
        );

        expect(
          report.fixedMarkdown,
          '## Chapter 1\n\n- First item\n- Second item\n- Third item\n',
        );
      },
    );

    test('is idempotent on auto-formatted output', () {
      const messy = '###引言   \n\n\n* 使用Flutter构建NoWave应用   \n+ 支持Markdown编辑\n';

      final first = LocalMarkdownLinter.lint(messy);
      final second = LocalMarkdownLinter.lint(first.fixedMarkdown);

      expect(first.appliedFixCount, greaterThan(0));
      expect(second.autoFixableCount, 0);
      expect(second.appliedFixCount, 0);
      expect(second.fixedMarkdown, first.fixedMarkdown);
    });

    test(
      'detects broken and unused reference-style links case-insensitively',
      () {
        const input = '''
Read [the guide][Guide] and [missing][Nowhere].

[guide]: https://nowave.app/guide
[unused]: https://nowave.app/unused
''';

        final report = LocalMarkdownLinter.lint(input);

        expect(
          report.issuesForRule(MarkdownLintRule.brokenReferenceLink),
          hasLength(1),
        );
        expect(
          report
              .issuesForRule(MarkdownLintRule.brokenReferenceLink)
              .first
              .message,
          contains('nowhere'),
        );
        expect(
          report.issuesForRule(MarkdownLintRule.unusedReferenceDefinition),
          hasLength(1),
        );
        expect(
          report
              .issuesForRule(MarkdownLintRule.unusedReferenceDefinition)
              .first
              .message,
          contains('unused'),
        );
        expect(report.hasErrors, isTrue);
        expect(report.hasWarnings, isTrue);
      },
    );

    test('detects duplicate and unresolved footnotes', () {
      const input = '''
Claim one[^1] and claim two[^missing].

[^1]: First definition.
[^1]: Duplicate definition.
''';

      final report = LocalMarkdownLinter.lint(input);

      expect(
        report.issuesForRule(MarkdownLintRule.duplicateFootnote),
        hasLength(1),
      );
      expect(
        report.issuesForRule(MarkdownLintRule.unresolvedFootnote),
        hasLength(1),
      );
      expect(report.hasErrors, isTrue);
    });

    test(
      'flags unsafe link schemes and empty link targets while allowing safe schemes',
      () {
        const input = '''
[Safe HTTPS](https://nowave.app)
[Safe Mail](mailto:editors@nowave.app)
[Anchor](#section-1)
[Relative](/articles/hello)
[XSS](javascript:alert(1))
[Data](data:text/html;base64,AAAA)
[Empty]()
''';

        final report = LocalMarkdownLinter.lint(input);

        final unsafe = report.issuesForRule(MarkdownLintRule.unsafeLinkScheme);
        final empty = report.issuesForRule(MarkdownLintRule.emptyLinkTarget);

        expect(unsafe, hasLength(2));
        expect(empty, hasLength(1));
        expect(report.hasErrors, isTrue);
      },
    );

    test('reports unclosed fenced code block as error', () {
      const input = '''
# Draft

```python
print("never closed")
''';

      final report = LocalMarkdownLinter.lint(input);

      final fenceIssues = report.issuesForRule(
        MarkdownLintRule.unbalancedFence,
      );
      expect(fenceIssues, hasLength(1));
      expect(fenceIssues.first.lineNumber, 3);
      expect(report.hasErrors, isTrue);
    });

    test('honors custom preferred list marker and disabled CJK spacing', () {
      const input = '- 测试Flutter\n';

      final formatted = LocalMarkdownLinter.format(
        input,
        options: const MarkdownLintOptions(
          preferredListMarker: '*',
          normalizeCjkLatinSpacing: false,
          ensureTrailingNewline: false,
        ),
      );

      expect(formatted, '* 测试Flutter');
    });
  });
}
