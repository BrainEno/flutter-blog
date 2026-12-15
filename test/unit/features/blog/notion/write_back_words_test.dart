import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_write_back.dart';
import 'package:belog/features/blog/presentation/notion/write_back_words.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The write-back screen's sentences, checked as behaviour.
///
/// A confirmation sheet's text is the thing an author agrees to, so the shapes worth
/// pinning here are the ones a reader can act on differently: the three reasons a body
/// stays behind must arrive as three different sentences, and only ever one of them at a
/// time. A sheet that printed two of them at once would be describing two different
/// workspaces, and the reader cannot tell which half to go check.
final _en = lookupAppLocalizations(const Locale('en'));
final _zh = lookupAppLocalizations(const Locale('zh'));

bool _hasHan(String text) => RegExp(r'[一-鿿]').hasMatch(text);

/// Lines that talk about the body, whichever of the four cases they are.
bool _isBodyLine(String line) =>
    line.contains('正文') ||
    line.contains('body') ||
    line.contains('text is not going') ||
    line.contains('Your edited text');

void main() {
  List<String> caveats(
    AppLocalizations l10n, {
    NotionWriteBodyOmission? bodyOmission,
    int? existingBodyBlocks,
    bool dateSkipped = false,
  }) => notionWriteBackCaveatLines(
    l10n,
    checkedRemote: true,
    remoteMoved: false,
    bodyOmission: bodyOmission,
    existingBodyBlocks: existingBodyBlocks,
    dateSkipped: dateSkipped,
  );

  group('notionWriteBackCaveatLines', () {
    test('正文写成时不出现任何一句正文说明', () {
      expect(caveats(_en).where(_isBodyLine), isEmpty);
      expect(caveats(_zh).where(_isBodyLine), isEmpty);
    });

    test('三种不写正文，是三句不同的话，而且一次只说一句', () {
      const cases = <NotionWriteBodyOmission?>[
        NotionWriteBodyOmission.notAsked,
        NotionWriteBodyOmission.unknown,
        NotionWriteBodyOmission.pageHasBody,
      ];
      for (final omission in cases) {
        final en = caveats(_en, bodyOmission: omission, existingBodyBlocks: 3);
        final zh = caveats(_zh, bodyOmission: omission, existingBodyBlocks: 3);
        expect(en.where(_isBodyLine).length, 1, reason: '$omission');
        expect(zh.where(_isBodyLine).length, 1, reason: '$omission');
      }
      final wordings = cases
          .map(
            (o) => caveats(
              _en,
              bodyOmission: o,
              existingBodyBlocks: 3,
            ).firstWhere(_isBodyLine),
          )
          .toList();
      expect(wordings.toSet().length, 3, reason: '$wordings');
      final chinese = cases
          .map(
            (o) => caveats(
              _zh,
              bodyOmission: o,
              existingBodyBlocks: 3,
            ).firstWhere(_isBodyLine),
          )
          .toList();
      expect(chinese.toSet().length, 3, reason: '$chinese');
      for (final line in chinese) {
        expect(_hasHan(line), isTrue, reason: line);
      }
    });

    test('页面已有几个正文块，那句话里就写着几个', () {
      final line = caveats(
        _zh,
        bodyOmission: NotionWriteBodyOmission.pageHasBody,
        existingBodyBlocks: 7,
      ).firstWhere(_isBodyLine);
      expect(line, contains('7'));
      // And the number is never invented: an ask that could not count says so in the
      // other sentence instead of writing "0 blocks" onto a page nobody read.
      final unknown = caveats(
        _zh,
        bodyOmission: NotionWriteBodyOmission.unknown,
      ).firstWhere(_isBodyLine);
      expect(unknown, isNot(contains('0')));
    });

    test('只在真的有日期栏时提日期', () {
      expect(caveats(_zh, dateSkipped: true), anyElement(contains('日期栏')));
      expect(
        caveats(_zh, dateSkipped: false),
        isNot(anyElement(contains('日期栏'))),
      );
    });
  });

  group('notionWriteBackRefusalSentence', () {
    test('每一条拒绝都真有一句话，两种语言都是', () {
      for (final refusal in NotionWriteBackRefusal.values) {
        final en = notionWriteBackRefusalSentence(_en, refusal);
        final zh = notionWriteBackRefusalSentence(_zh, refusal);
        expect(en.trim(), isNotEmpty, reason: '$refusal');
        expect(zh.trim(), isNotEmpty, reason: '$refusal');
        if (refusal != NotionWriteBackRefusal.ledgerRefused) {
          expect(_hasHan(zh), isTrue, reason: '$refusal -> $zh');
        }
        expect(
          zh,
          isNot(
            anyOf(startsWith('notionWrite'), startsWith('NotionWriteBack')),
          ),
          reason: '$refusal must not leak an app key',
        );
      }
    });

    test('自相矛盾的拒绝不与其它拒绝共用一句话', () {
      final contradiction = notionWriteBackRefusalSentence(
        _en,
        NotionWriteBackRefusal.bodyContradiction,
      );
      expect(
        contradiction,
        isNot(
          notionWriteBackRefusalSentence(
            _en,
            NotionWriteBackRefusal.nothingToWrite,
          ),
        ),
      );
      expect(
        contradiction,
        isNot(
          notionWriteBackRefusalSentence(
            _en,
            NotionWriteBackRefusal.parentUnknown,
          ),
        ),
      );
      expect(contradiction.toLowerCase(), contains('nothing was sent'));
    });

    test('没有措辞的 ledger 拒绝带着发送端自己的句子走', () {
      const failure = Failure('正文已经写了三个块，第四次被拒。');
      expect(
        notionWriteBackRefusalSentence(
          _en,
          NotionWriteBackRefusal.ledgerRefused,
          failure: failure,
        ),
        failure.message,
      );
    });
  });
}
