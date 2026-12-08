import 'package:belog/core/content_source/backend_switch_service.dart';
import 'package:belog/core/l10n/backend_switch_l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every outcome a switch can have says something, and says something
/// different from the others.
///
/// The copy is a switch over the outcomes, so a new outcome cannot compile
/// without a sentence. This test is the other half: it says the sentences
/// are not the same sentence - two outcomes sharing one message would be a
/// reader told "nothing changed" for a switch that did change - and that
/// none of them is empty.
void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('every outcome has its own sentence, in both languages', () {
    final zhMessages = <String>{};
    final enMessages = <String>{};
    for (final outcome in BackendSwitchOutcome.values) {
      final chinese = localizedBackendSwitchOutcome(zh, outcome);
      final english = localizedBackendSwitchOutcome(en, outcome);
      expect(chinese.trim(), isNotEmpty);
      expect(english.trim(), isNotEmpty);
      zhMessages.add(chinese);
      enMessages.add(english);
    }
    expect(zhMessages, hasLength(BackendSwitchOutcome.values.length));
    expect(enMessages, hasLength(BackendSwitchOutcome.values.length));
  });

  test('a failed switch says the reader is signed out', () {
    // The one fact a reader cannot work out on their own: the switch signs
    // them out of the origin they were on *before* it can fail, so a failure
    // that only said "nothing changed" would leave them looking for a
    // session that is gone.
    expect(
      localizedBackendSwitchOutcome(
        en,
        BackendSwitchOutcome.applyFailed,
      ),
      contains('signed out'),
    );
  });
}
