import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/core/content_source/source_switch_service.dart';
import 'package:belog/core/l10n/content_source_l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The words about content sources: one name per kind, one sentence per
/// switch outcome.
///
/// Two things are pinned, and both are the failure this mapping exists to
/// prevent:
///
/// * every outcome says something, and says something different from the
///   others - two outcomes sharing a sentence would tell a reader "nothing
///   changed" about a switch that did, which is the same class of lie as a
///   receipt that reports zero requests after a batch landed;
/// * every source kind has a name in both catalogs, because the sheet lists
///   whatever the registry holds and an unnamed source would arrive as a row
///   with nothing in it.
void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('every switch outcome has its own sentence, in both languages', () {
    final zhMessages = <String>{};
    final enMessages = <String>{};
    for (final outcome in SourceSwitchOutcome.values) {
      final chinese = localizedSourceSwitchOutcome(zh, outcome);
      final english = localizedSourceSwitchOutcome(en, outcome);
      expect(chinese.trim(), isNotEmpty);
      expect(english.trim(), isNotEmpty);
      zhMessages.add(chinese);
      enMessages.add(english);
    }
    expect(zhMessages, hasLength(SourceSwitchOutcome.values.length));
    expect(enMessages, hasLength(SourceSwitchOutcome.values.length));
  });

  test(
    'a refusal says the source is not set up, not that the switch broke',
    () {
      // The two are different answers and the reader acts on them differently:
      // one means go configure the workspace, the other means try again.
      expect(
        localizedSourceSwitchOutcome(en, SourceSwitchOutcome.notConfigured),
        contains('not set up'),
      );
      expect(
        localizedSourceSwitchOutcome(en, SourceSwitchOutcome.failed),
        contains('did not happen'),
      );
    },
  );

  test('every source kind is named, and no two share a name', () {
    final zhNames = <String>{};
    final enNames = <String>{};
    for (final id in ContentSourceId.values) {
      final chinese = sourceDisplayName(zh, id);
      final english = sourceDisplayName(en, id);
      expect(chinese.trim(), isNotEmpty);
      expect(english.trim(), isNotEmpty);
      zhNames.add(chinese);
      enNames.add(english);
    }
    expect(zhNames, hasLength(ContentSourceId.values.length));
    expect(enNames, hasLength(ContentSourceId.values.length));
  });

  test('a name is a kind and never a claim about reaching it', () {
    // `ContentSourceStatus` keeps reachability out of the line for a reason
    // (ADR 0007): a header that says "connected" goes stale under the
    // reader's fingers. The names are the first place that could creep back
    // in, so the rule is stated where the words are made.
    final catalogs = [zh, en];
    for (final id in ContentSourceId.values) {
      for (final catalog in catalogs) {
        final name = sourceDisplayName(catalog, id).toLowerCase();
        expect(name, isNot(contains('connected')));
        expect(name, isNot(contains('offline')));
      }
    }
  });
}
