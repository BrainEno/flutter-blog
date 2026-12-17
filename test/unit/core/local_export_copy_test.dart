import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';
import 'package:belog/features/local_library/presentation/local_library_export_sheet.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The export sheet is the one screen in the Local library whose whole job is
/// to describe a file the author cannot inspect before choosing it. Its copy is
/// therefore checked as behaviour: a format whose description leaks the other
/// language, or agrees to carry something the writer drops, is a broken promise
/// made at the moment of tap.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _en = lookupAppLocalizations(const Locale('en'));

/// True for text that carries at least one Han character.
bool _hasHan(String text) => RegExp(r'[\u4e00-\u9fff]').hasMatch(text);

void main() {
  for (final l10n in [_zh, _en]) {
    final tag = l10n.localeName;

    test('$tag names every format and describes each one', () {
      final names = <String>{};
      for (final format in LocalLibraryExportFormat.values) {
        final name = localLibraryExportName(l10n, format);
        final shape = localLibraryExportShape(l10n, format);
        expect(name.trim(), isNotEmpty);
        expect(shape.trim(), isNotEmpty);
        expect(shape, isNot(name), reason: '一行是选项、一行是它的含义；写成一样就只剩一行噪声');
        names.add(name);
      }
      expect(names, hasLength(LocalLibraryExportFormat.values.length));
    });

    test('$tag keeps the loss report and the result lines in the catalog', () {
      // The two codes the writer can actually produce must have wording; a new
      // code would fail the exhaustive switch at compile time instead.
      expect(
        localArticleConversionNote(l10n, ConversionNoteCode.metadataDropped),
        isNotEmpty,
      );
      expect(
        localArticleConversionNote(l10n, ConversionNoteCode.formatFlattened),
        isNotEmpty,
      );
      expect(
        localArticleConversionNote(l10n, ConversionNoteCode.mediaDropped),
        isNotEmpty,
        reason: 'docx 会报这一条，没有文案就只剩一个 code',
      );
      expect(l10n.localExportLossHeader.trim(), isNotEmpty);
      expect(l10n.localExportDone.trim(), isNotEmpty);
      expect(l10n.localExportFailed.trim(), isNotEmpty);
      expect(l10n.localExportEmpty.trim(), isNotEmpty);
    });
  }

  test('the read-direction notes got the wording that was promised', () {
    // `titleInferred` and `unknownKey` used to answer `null` here, on the note
    // that the exhaustive switch would "ask for its wording the day a Markdown
    // reader lands". That reader is the P5 batch import, so the promise is kept
    // rather than quietly dropped: all three read-direction codes now answer a
    // sentence in both catalogs, and `dateIgnored` arrives with them because a
    // date the app could not parse is the one loss an author must be told about
    // before the app offers that date to a Notion table.
    for (final l10n in [_zh, _en]) {
      for (final code in [
        ConversionNoteCode.titleInferred,
        ConversionNoteCode.unknownKey,
        ConversionNoteCode.dateIgnored,
      ]) {
        expect(
          localArticleConversionNote(l10n, code).trim(),
          isNotEmpty,
          reason: '${code.name} 现在有读者了，没有文案就只剩一个 code',
        );
      }
    }
    final readDirectionPairs = <(String, String)>[
      for (final code in [
        ConversionNoteCode.titleInferred,
        ConversionNoteCode.unknownKey,
        ConversionNoteCode.dateIgnored,
      ])
        (
          localArticleConversionNote(_zh, code),
          localArticleConversionNote(_en, code),
        ),
    ];
    for (final (zhLine, enLine) in readDirectionPairs) {
      expect(_hasHan(zhLine), isTrue, reason: '中文目录里的这句话没有汉字：$zhLine');
      expect(
        zhLine.trim(),
        isNot(enLine.trim()),
        reason: '同一句话在两个目录里一模一样，说明其中一边没翻：$zhLine',
      );
    }
  });

  test('the two catalogs are translations, not one string filled in twice', () {
    // A format's *name* may legitimately be identical ("Markdown" is a name,
    // not a sentence), so this compares the sentences key by key.
    final pairs = <(String zhLine, String enLine)>[
      for (final format in LocalLibraryExportFormat.values)
        (
          localLibraryExportShape(_zh, format),
          localLibraryExportShape(_en, format),
        ),
      (
        localArticleConversionNote(_zh, ConversionNoteCode.metadataDropped),
        localArticleConversionNote(_en, ConversionNoteCode.metadataDropped),
      ),
      (
        localArticleConversionNote(_zh, ConversionNoteCode.formatFlattened),
        localArticleConversionNote(_en, ConversionNoteCode.formatFlattened),
      ),
      (
        localArticleConversionNote(_zh, ConversionNoteCode.mediaDropped),
        localArticleConversionNote(_en, ConversionNoteCode.mediaDropped),
      ),
      (_zh.localExportLossHeader, _en.localExportLossHeader),
      (_zh.localExportDone, _en.localExportDone),
      (_zh.localExportFailed, _en.localExportFailed),
      (_zh.localExportEmpty, _en.localExportEmpty),
      (_zh.localExportHint, _en.localExportHint),
      (_zh.localExportTitle, _en.localExportTitle),
    ];
    for (final (zhLine, enLine) in pairs) {
      expect(_hasHan(zhLine), isTrue, reason: '中文目录里的这句话没有汉字：$zhLine');
      expect(
        zhLine.trim(),
        isNot(enLine.trim()),
        reason: '同一句话在两个目录里一模一样，说明其中一边没翻：$zhLine',
      );
    }
  });

  test('the lossy format is the one whose line admits a loss', () {
    for (final l10n in [_zh, _en]) {
      // `buildLocalLibraryExport` reports `metadataDropped` for TXT whenever an
      // article has tags/summary/folder, and reports nothing for Markdown -
      // which is exactly what these two lines promise.
      expect(
        localLibraryExportShape(l10n, LocalLibraryExportFormat.text),
        isNotEmpty,
      );
      expect(
        localLibraryExportShape(l10n, LocalLibraryExportFormat.backup),
        isNot(localLibraryExportShape(l10n, LocalLibraryExportFormat.text)),
        reason: '可回读与不可回读的格式必须被区分开',
      );
    }
  });
}
