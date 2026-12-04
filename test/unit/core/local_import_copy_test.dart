import 'dart:io';

import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/presentation/local_library_import_sheet.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The import screen's copy, checked as behaviour.
///
/// Import is the one action in this feature that can take an author's text
/// away, so its wording is not decoration: a refusal with no sentence, a count
/// that ignores its number, or a caveat nobody can reach is the difference
/// between a considered overwrite and a silent one. The sibling
/// `local_export_copy_test.dart` holds the same line for exporting.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _en = lookupAppLocalizations(const Locale('en'));

/// True for text that carries at least one Han character.
bool _hasHan(String text) => RegExp(r'[\u4e00-\u9fff]').hasMatch(text);

/// The presentation files that are allowed to show these strings.
const _screens = [
  'lib/features/local_library/presentation/local_library_page.dart',
  'lib/features/local_library/presentation/local_library_import_sheet.dart',
];

void main() {
  for (final l10n in [_zh, _en]) {
    final tag = l10n.localeName;

    test('$tag names a sentence for every reason a file can be refused', () {
      // Exhaustive over the enum rather than a list: a new
      // `LocalArticleFormatIssue` has to arrive with wording, and the only way
      // to make that true in a test is to iterate the values.
      for (final issue in LocalArticleFormatIssue.values) {
        expect(
          localLibraryImportIssue(l10n, issue).trim(),
          isNotEmpty,
          reason: '${issue.name} 没有句子，界面就只能耸肩',
        );
      }
    });

    test('$tag describes the plan it is showing', () {
      expect(l10n.localImportTitle.trim(), isNotEmpty);
      expect(l10n.localImportHint.trim(), isNotEmpty);
      expect(l10n.localImportConfirm.trim(), isNotEmpty);
      expect(l10n.localImportReplacedHeader.trim(), isNotEmpty);
      expect(l10n.localImportUnproven.trim(), isNotEmpty);
      expect(l10n.localImportRefusedHeader.trim(), isNotEmpty);
      expect(l10n.localImportDone(2, 3).trim(), isNotEmpty);
      expect(l10n.localImportNothingToWrite.trim(), isNotEmpty);
      expect(l10n.localImportEmptyFile.trim(), isNotEmpty);
      expect(l10n.localImportFailed.trim(), isNotEmpty);
    });
  }

  test('the counts show the number, and the two numbers are not confused', () {
    // A `{count}` never wired into the sentence, or a `replaced` copied from
    // `added`, reads perfectly well and lies on every screen in the app.
    for (final l10n in [_zh, _en]) {
      expect(
        l10n.localImportAdds(1),
        isNot(l10n.localImportAdds(2)),
        reason: '数量这句话里没有数量',
      );
      expect(l10n.localImportReplaces(1), isNot(l10n.localImportReplaces(3)));
      expect(
        l10n.localImportUnchanged(0),
        isNot(l10n.localImportUnchanged(4)),
      );
      expect(
        l10n.localImportDone(1, 2),
        isNot(l10n.localImportDone(2, 1)),
        reason: '两个数在句子里被写成了同一个',
      );
    }
  });

  test('the six reasons are six different sentences', () {
    // Each one has a different remedy - another file, a fresh export, a newer
    // app - so sharing a sentence would be the screen throwing that away.
    for (final l10n in [_zh, _en]) {
      final said = LocalArticleFormatIssue.values
          .map((issue) => localLibraryImportIssue(l10n, issue).trim())
          .toList();
      expect(said.toSet(), hasLength(said.length));
    }
  });

  test('the two catalogs are translations, not one string filled in twice', () {
    final pairs = <(String, String)>[
      (_zh.localImportTitle, _en.localImportTitle),
      (_zh.localImportHint, _en.localImportHint),
      (_zh.localImportConfirm, _en.localImportConfirm),
      (_zh.localImportReplacedHeader, _en.localImportReplacedHeader),
      (_zh.localImportUnproven, _en.localImportUnproven),
      (_zh.localImportRefusedHeader, _en.localImportRefusedHeader),
      (_zh.localImportNothingToWrite, _en.localImportNothingToWrite),
      (_zh.localImportEmptyFile, _en.localImportEmptyFile),
      (_zh.localImportFailed, _en.localImportFailed),
      for (final issue in LocalArticleFormatIssue.values)
        (
          localLibraryImportIssue(_zh, issue),
          localLibraryImportIssue(_en, issue),
        ),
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

  test('every import string has a screen that can show it', () {
    // The rule the export side writes down in prose - a catalog line no widget
    // can reach is worse than a missing one - checked here by looking for the
    // getter in the two files that render this flow.
    final sources = [
      for (final path in _screens) File(path).readAsStringSync(),
    ].join('\n');
    const shown = [
      'localLibraryImportAction',
      'localImportTitle',
      'localImportHint',
      'localImportAdds',
      'localImportReplaces',
      'localImportUnchanged',
      'localImportReplacedHeader',
      'localImportUnproven',
      'localImportRefusedHeader',
      'localImportConfirm',
      'localImportDone',
      'localImportNothingToWrite',
      'localImportEmptyFile',
      'localImportFailed',
      'localImportIssueNotABackup',
      'localImportIssueEdited',
      'localImportIssueNewerVersion',
      'localImportIssueUnknownAlgorithm',
      'localImportIssueMalformed',
      'localImportIssueTooLarge',
    ];
    for (final key in shown) {
      expect(sources, contains('l10n.$key'), reason: '目录里有它：$key');
    }
  });

  test('only the page and the sheet speak this copy', () {
    // A third file would mean the flow spread past its screen, and the count
    // assertions above would stop covering it.
    final speaking = Directory('lib/features/local_library/presentation')
        .listSync()
        .whereType<File>()
        .where(
          (file) =>
              file.readAsStringSync().contains('localImportAdds') ||
              file.readAsStringSync().contains('localImportUnproven'),
        )
        .map((file) => file.path.split('/').last)
        .toSet();
    expect(speaking, {
      'local_library_page.dart',
      'local_library_import_sheet.dart',
    });
  });
}
