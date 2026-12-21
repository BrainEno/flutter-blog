import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:belog/core/config/app_limits.dart';
import 'package:belog/features/local_library/data/local_library_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_markdown_import.dart';
import 'package:belog/features/local_library/domain/local_docx_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:file_selector/file_selector.dart';

/// The platform side of the Markdown batch: what a picker's answer costs, and what
/// comes back from bytes this build cannot turn into an article.
///
/// The batch's *decisions* are pinned in `markdown_import_test.dart`, and the
/// page's handling of them in `local_library_markdown_import_test.dart`. This file
/// is the only place the four seams are answered by something other than a test
/// double of the importer itself - which matters because every limit decided here is
/// a promise about work the app does not do: the caps are answered from sizes, so a
/// refused batch has read nothing, and one unreadable file never cancels the rest.
///
/// Nothing here touches a disk: [XFile] is a path with a few methods, and all four
/// methods this code calls are injected.

final _t0 = DateTime.utc(2026, 12, 6, 9);

LocalArticle _article() => LocalArticle(
  id: 'local:0123456789abcdef',
  title: '第一篇',
  body: '正文一段。',
  createdAt: _t0,
  updatedAt: _t0,
);

/// A file the author picked: a name, and either text or the bytes to answer with.
class _Picked {
  _Picked(this.name, {this.text, this.raw, this.size});

  final String name;
  final String? text;
  final Uint8List? raw;

  /// The size the platform reports, which is deliberately *not* derived from
  /// [bytes]: the whole point of the two batch caps is that they are decided from
  /// this number alone, so a test has to be able to report a size of 8 MiB for a
  /// file holding nine bytes.
  int? size;

  /// A clock the platform cannot name is an answer, not a failure.
  bool clockFails = false;

  Uint8List get bytes => raw ?? Uint8List.fromList(utf8.encode(text ?? ''));
  XFile get file => XFile('vault/$name');
}

class _Platform {
  _Platform(this.picked);

  final List<_Picked> picked;
  int sizes = 0;
  int reads = 0;
  int clocks = 0;

  _Picked _byName(String name) =>
      picked.firstWhere((file) => file.name == name);

  LocalMarkdownPicker get pick =>
      () async => [for (final file in picked) file.file];

  LocalMarkdownSizer get size => (file) async {
    sizes++;
    return _byName(file.name).size ?? _byName(file.name).bytes.length;
  };

  LocalMarkdownReader get read => (file) async {
    reads++;
    return _byName(file.name).bytes;
  };

  LocalMarkdownModTimeReader get modified => (file) async {
    clocks++;
    final entry = _byName(file.name);
    if (entry.clockFails) {
      throw const FileSystemException('no time to give');
    }
    return _t0;
  };

  LocalLibraryMarkdownImporter build() => LocalLibraryMarkdownImporter(
    pick: pick,
    size: size,
    read: read,
    modified: modified,
  );
}

void main() {
  test('an empty answer from the picker is a cancelled import', () async {
    final platform = _Platform([]);
    expect(await platform.build().requestMarkdownFiles(), isNull);
    expect(platform.sizes, 0);
    expect(platform.reads, 0);
  });

  test('the file cap is paid for before anything is read', () async {
    final platform = _Platform([
      for (var i = 0; i < AppLimits.markdownImportMaxFiles + 1; i++)
        _Picked('n$i.md', text: '# T\n\n$i\n'),
    ]);
    await expectLater(
      platform.build().requestMarkdownFiles(),
      throwsA(
        predicate<LocalArticleMarkdownBatchLimit>(
          (error) =>
              error.issue == LocalArticleMarkdownIssue.tooManyFiles &&
              error.fileCount == AppLimits.markdownImportMaxFiles + 1,
        ),
      ),
    );
    // The count is the whole answer, so nothing else may have been paid for.
    expect(platform.sizes, 0);
    expect(platform.reads, 0);
  });

  test('the byte cap is answered with every file unread', () async {
    // Each file is one byte under the per-file cap, so no single file is over any
    // limit: only the sum is. That is the case the total exists for, and it must be
    // refused while the bytes are still on the other side of the seam.
    final big = AppLimits.markdownImportMaxFileBytes - 1;
    final count = (AppLimits.markdownImportMaxTotalBytes / big).ceil() + 1;
    final platform = _Platform([
      for (var i = 0; i < count; i++) _Picked('big$i.md', text: 'x', size: big),
    ]);
    await expectLater(
      platform.build().requestMarkdownFiles(),
      throwsA(
        predicate<LocalArticleMarkdownBatchLimit>(
          (error) =>
              error.issue == LocalArticleMarkdownIssue.tooManyBytes &&
              error.totalBytes > AppLimits.markdownImportMaxTotalBytes,
        ),
      ),
    );
    expect(platform.sizes, count);
    expect(platform.reads, 0);
  });

  test('an oversized file does not price the rest of the batch out', () async {
    // The defect these two cases pin. The aggregate used to be summed over every
    // picked file *before* the per-file cap had removed the ones that were never
    // going to be read, so one 30 MB export among small notes threw
    // "this batch is too large, nothing was read" - about a selection the app would
    // have imported in a few hundred kilobytes, and the opposite of the promise the
    // sheet makes in its own words: a bad file is named and the rest come in.
    final platform = _Platform([
      _Picked('monster.md', text: '# T\n\nx\n', size: 30 * 1024 * 1024),
      _Picked('a.md', text: '# A\n\nx\n'),
      _Picked('b.md', text: '# B\n\ny\n'),
    ]);
    final selection = (await platform.build().requestMarkdownFiles())!;
    expect(
      [for (final file in selection.files) file.name],
      ['a.md', 'b.md'],
    );
    expect(selection.refusals.single.fileName, 'monster.md');
    expect(selection.refusals.single.issue, LocalArticleMarkdownIssue.tooLarge);
    // Still no read of the file that was refused: the budget is about memory, and
    // reading it to find out it was too big is the failure the cap exists to avoid.
    expect(platform.reads, 2);
  });

  test('several oversized files still leave the valid ones', () async {
    // The same rule with more than one offender, because the arithmetic that went
    // wrong was a sum: three oversized files are three times the raw total, while
    // the readable part of this selection is still nothing.
    final platform = _Platform([
      _Picked('big1.md', text: 'x', size: 8 * 1024 * 1024),
      _Picked('small1.md', text: '# A\n\nx\n'),
      _Picked('big2.md', text: 'x', size: 8 * 1024 * 1024),
      _Picked('small2.md', text: '# B\n\ny\n'),
      _Picked('big3.md', text: 'x', size: 8 * 1024 * 1024),
    ]);
    final selection = (await platform.build().requestMarkdownFiles())!;
    expect(
      [for (final file in selection.files) file.name],
      ['small1.md', 'small2.md'],
    );
    expect(
      [for (final refusal in selection.refusals) refusal.fileName],
      ['big1.md', 'big2.md', 'big3.md'],
    );
    expect(
      [for (final refusal in selection.refusals) refusal.issue],
      [
        LocalArticleMarkdownIssue.tooLarge,
        LocalArticleMarkdownIssue.tooLarge,
        LocalArticleMarkdownIssue.tooLarge,
      ],
    );
    expect(platform.reads, 2);
  });

  test('the cap binds when readable files alone are too big', () async {
    // Fixing the accounting must not cost the protection: eligible bytes over the
    // aggregate still refuse the batch, before a single read - and the figures the
    // refusal carries describe what would have been read, not the raw selection.
    const big = 1024 * 1024; // a megabyte each, well under the per-file cap
    final platform = _Platform([
      _Picked('monster.md', text: 'x', size: 40 * big),
      for (var i = 0; i < 20; i++) _Picked('note$i.md', text: 'x', size: big),
    ]);
    await expectLater(
      platform.build().requestMarkdownFiles(),
      throwsA(
        predicate<LocalArticleMarkdownBatchLimit>(
          (error) =>
              error.issue == LocalArticleMarkdownIssue.tooManyBytes &&
              error.fileCount == 20 &&
              error.totalBytes == 20 * big,
        ),
      ),
    );
    expect(platform.reads, 0);
  });

  test('one oversized file is named, and it is not fatal', () async {
    final platform = _Platform([
      _Picked('huge.md', text: '# T\n\nx\n', size: 4 * 1024 * 1024),
      _Picked('ok.md', text: '# U\n\ny\n'),
    ]);
    final selection = await platform.build().requestMarkdownFiles();
    expect(selection, isNotNull);
    expect(selection!.files, hasLength(1));
    expect(selection.files.single.name, 'ok.md');
    expect(selection.refusals.single.fileName, 'huge.md');
    expect(selection.refusals.single.issue, LocalArticleMarkdownIssue.tooLarge);
    // One bad file cancelling a batch would make a single stray export in a
    // two-hundred-file vault an import that cannot be done at all.
    expect(platform.reads, 1);
  });

  test('bytes that are not text are refused by name', () async {
    final platform = _Platform([
      _Picked(
        'notes.md',
        raw: Uint8List.fromList([0xff, 0xfe, 0x41, 0x00, 0x00]),
      ),
    ]);
    final selection = await platform.build().requestMarkdownFiles();
    expect(selection!.files, isEmpty);
    expect(selection.refusals.single.fileName, 'notes.md');
    expect(selection.refusals.single.issue, LocalArticleMarkdownIssue.notText);
  });

  test('a Word file is refused for what it holds', () async {
    final written = buildLocalLibraryDocx([_article()], now: _t0);
    final platform = _Platform([
      _Picked('renamed-as-markdown.md', raw: written.bytes),
    ]);
    final selection = await platform.build().requestMarkdownFiles();
    expect(selection!.files, isEmpty);
    expect(
      selection.refusals.single.issue,
      LocalArticleMarkdownIssue.wordDocument,
      reason: '认的是字节，不是扩展名',
    );
  });

  test('a clock the platform cannot name is no clock', () async {
    final platform = _Platform([
      _Picked('shared.md', text: '# T\n\nx\n')..clockFails = true,
    ]);
    final selection = await platform.build().requestMarkdownFiles();
    expect(selection!.files.single.modifiedAt, isNull);
    expect(selection.refusals, isEmpty);
    // And the attempt was still made once, so the absence is a checked answer
    // rather than a field nobody looked at.
    expect(platform.clocks, 1);
  });

  test('the extension is not the filter', () async {
    final platform = _Platform([
      _Picked('note.markdown', text: '# A\n\nx\n'),
      _Picked('plain.txt', text: '# B\n\ny\n'),
      _Picked('no-extension', text: '# C\n\nz\n'),
      _Picked('empty.md', text: ''),
    ]);
    final selection = (await platform.build().requestMarkdownFiles())!;
    // Four files come back, and the empty one is among them. An empty `.md` is
    // still *text*, which is the only question this layer asks; whether an empty
    // note is an article is the domain's, and `readMarkdownImportBatch` is the one
    // that refuses it by name. Answering that in both layers would let the two
    // disagree about what "could not be read" means on the sheet.
    expect(
      [for (final file in selection.files) file.name],
      ['note.markdown', 'plain.txt', 'no-extension', 'empty.md'],
    );
    // Nothing was refused: an empty file is readable text, not a bad pick.
    expect(selection.refusals, isEmpty);
  });
}
