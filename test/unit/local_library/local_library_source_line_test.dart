import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/features/local_library/presentation/local_library_source_line.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The row that tells an author which content source this build has.
///
/// Checked as copy-as-behaviour, the way the export sheet is: two builds of this
/// app look identical and differ in exactly this sentence, so what matters is
/// not that a string exists but that it cannot be read as a promise the build
/// does not keep. A launch without `API_BASE_URL` must not hint at a backend,
/// and a launch with one must not imply the device library was uploaded to it.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _en = lookupAppLocalizations(const Locale('en'));

bool _hasHan(String text) => RegExp(r'[一-鿿]').hasMatch(text);

void main() {
  const backend = 'https://blog.example.invalid/base';

  for (final l10n in [_zh, _en]) {
    final tag = l10n.localeName;

    test('$tag says the list is the device in both cases', () {
      final device = localLibrarySourceLine(
        l10n,
        ContentSourceStatus.deviceOnly,
      );
      final withBackend = localLibrarySourceLine(
        l10n,
        const ContentSourceStatus(remoteNamespace: backend),
      );

      expect(device.trim(), isNotEmpty);
      expect(withBackend.trim(), isNotEmpty);
      // The row is about where the *list* lives. It never says the local
      // library moved somewhere.
      expect(
        device,
        contains(tag == 'zh' ? '这台设备' : 'this device'),
        reason: '$tag: 来源那一行必须先把「读自哪里」说清楚',
      );
      expect(withBackend, contains(tag == 'zh' ? '这台设备' : 'this device'));
      expect(withBackend, isNot(device), reason: '$tag: 两个分支必须不同');
    });

    test('$tag names the backend by its namespace, verbatim', () {
      final line = localLibrarySourceLine(
        l10n,
        const ContentSourceStatus(remoteNamespace: backend),
      );

      expect(line, contains(backend));
      // Not a name someone chose: the same string that scopes the rows, and
      // with no credential slot in it.
      expect(line, isNot(contains('@')));
      expect(line, isNot(contains('token')));
    });

    test('$tag keeps the two locales from drifting into each other', () {
      final device = localLibrarySourceLine(
        l10n,
        ContentSourceStatus.deviceOnly,
      );

      expect(_hasHan(device), tag == 'zh', reason: '$tag: 语言没对上');
    });
  }

  test('the no-remote row does not imply a backend exists', () {
    for (final l10n in [_en, _zh]) {
      final line = localLibrarySourceLine(l10n, ContentSourceStatus.deviceOnly);

      expect(line, isNot(contains('://')));
      expect(line.toLowerCase(), isNot(contains('http')));
    }
  });

  test('the with-remote row says plainly that Local is not pushed to it', () {
    final line = localLibrarySourceLine(
      _en,
      const ContentSourceStatus(remoteNamespace: backend),
    );
    final zh = localLibrarySourceLine(
      _zh,
      const ContentSourceStatus(remoteNamespace: backend),
    );

    expect(line.toLowerCase(), contains('not uploaded'));
    expect(zh, contains('不会'));
    // And it is not a sync claim in either language.
    expect(line.toLowerCase(), isNot(contains('will upload')));
    expect(zh, isNot(contains('已上传')));
  });
}
