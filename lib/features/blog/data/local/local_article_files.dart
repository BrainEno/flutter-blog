import 'dart:convert';
import 'dart:io';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/data/local/sqlite_local_article_store.dart';
import 'package:belog/features/blog/domain/files/local_article_files_port.dart';
import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/files/article_file_codec.dart';
import 'package:belog/features/blog/domain/files/article_file_format.dart';
import 'package:belog/features/blog/domain/sources/article_source_port.dart';
import 'package:fpdart/fpdart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Markdown, plain text, DOCX and JSON import/export for the device's own
/// articles, and the JSON backup/restore of the whole local library.
///
/// It writes real files in the app's own `article_exports/` directory and hands
/// them to the system share sheet - the same door the diagnostics export and
/// the profile data export already use - so nothing leaves the device without
/// the author picking a destination. Import reads the bytes in memory, never
/// copies the picked file, and never contacts a source.
class LocalArticleFiles implements LocalArticleFilesPort {
  LocalArticleFiles({
    required this.store,
    this.codec = const ArticleFileCodec(),
    Future<Directory> Function()? documentsDirectory,
    Future<void> Function(XFile file, String title)? share,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _share = share ?? _shareWithSystemSheet;

  final SqliteLocalArticleStore store;
  final ArticleFileCodec codec;
  final Future<Directory> Function() _documentsDirectory;
  final Future<void> Function(XFile file, String title) _share;

  /// Directory exports are written to, inside the app's documents folder.
  static const exportDirectoryName = 'article_exports';

  /// A backup file's envelope. The version is explicit so a future format can
  /// be told apart from this one instead of being half-read.
  static const backupFormat = 'nowave-local-backup';
  static const backupVersion = 1;

  static Future<void> _shareWithSystemSheet(XFile file, String title) async {
    await SharePlus.instance.share(ShareParams(title: title, files: [file]));
  }

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  /// Reads one file and stores it as a new local article.
  ///
  /// The article is always a draft: an imported file has not been reviewed on
  /// this device, and publishing straight from a file would be a write nobody
  /// confirmed.
  @override
  Future<Either<Failure, Article>> importFile({
    required String fileName,
    required List<int> bytes,
  }) async {
    final format = ArticleFileFormat.fromFileName(fileName);
    if (format == null) {
      return left(
        const Failure(
          '不支持这种文件类型',
          kind: FailureKind.validation,
          code: 'local.import_unsupported_type',
        ),
      );
    }
    try {
      if (format == ArticleFileFormat.json) {
        // A JSON file may be a backup (many articles) rather than one article.
        final restored = await tryRestoreBackup(
          bytes,
          findByRemote: (article) => article.remote == null
              ? Future<Article?>.value(null)
              : store.findByRemote(article.remote!.source, article.remote!.id),
        );
        if (restored != null) {
          return restored.match(
            (failure) => left(failure),
            (count) => left(
              Failure(
                '这是一个包含 $count 篇文章的备份，请使用「从备份恢复」',
                kind: FailureKind.validation,
                code: 'local.import_is_backup',
              ),
            ),
          );
        }
      }
      final imported = codec.read(format, bytes, fileName: fileName);
      return store.insertImported(
        title: imported.title,
        body: imported.body,
        summary: imported.summary,
        tags: imported.tags,
        folder: imported.folder,
        isDraft: true,
        contentFormat: format == ArticleFileFormat.text
            ? ArticleContentFormat.plainText
            : ArticleContentFormat.markdown,
        contentLoss: imported.contentLoss,
      );
    } on ArticleFileException catch (error) {
      return left(fileFailure(error));
    } on Object catch (error) {
      return left(
        Failure(
          '导入失败',
          kind: FailureKind.storage,
          code: 'local.import_failed',
          cause: error,
        ),
      );
    }
  }

  /// Parses a backup without writing anything. Null when [bytes] is not a
  /// backup envelope at all (an ordinary article JSON, for example).
  @override
  Future<Either<Failure, int>?> tryRestoreBackup(
    List<int> bytes, {
    Future<Article?> Function(Article article)? findByRemote,
  }) async {
    final envelope = _parseBackup(bytes);
    if (envelope == null) return null;
    var restored = 0;
    for (final article in envelope) {
      // A backup is restored idempotently: an article the device already holds
      // under the same (source, id) pair is updated rather than duplicated, so
      // restoring the same file twice adds nothing. An article with no remote
      // link (written here) is always new - its local id is not in the backup.
      final existing = article.remote == null
          ? null
          : await findByRemote?.call(article);
      if (existing != null) {
        await store.save(
          id: existing.ref.id,
          draft: ArticleDraft(
            title: article.title,
            body: article.body,
            summary: article.summary,
            tags: article.tags,
            folder: article.folder,
            isDraft: article.isDraft,
            contentFormat: article.contentFormat,
            contentLoss: article.contentLoss,
          ),
          updatedAt: article.updatedAt,
        );
        restored += 1;
        continue;
      }
      final saved = await store.insertImported(
        title: article.title,
        body: article.body,
        summary: article.summary,
        tags: article.tags,
        folder: article.folder,
        isDraft: article.isDraft,
        contentFormat: article.contentFormat,
        contentLoss: article.contentLoss,
        remote: article.remote,
        sync: article.sync,
      );
      if (saved.isRight()) restored += 1;
    }
    return right(restored);
  }

  /// Articles in a backup, or null when the bytes are not one.
  List<Article>? _parseBackup(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      if (decoded['format'] != backupFormat) return null;
      final articles = decoded['articles'];
      if (articles is! List) return null;
      final restored = <Article>[];
      for (final entry in articles) {
        if (entry is! Map) continue;
        final article = Article.fromJson(entry.cast<String, Object?>());
        if (article != null) restored.add(article);
      }
      return restored;
    } on FormatException {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  /// Writes [article] as [format] and opens the share sheet.
  ///
  /// [includeMetadata] writes the front matter (Markdown) or the header block
  /// (text) that makes an exported file self-describing. It is off for an
  /// export meant to be pasted elsewhere and on for a file kept as a record.
  @override
  Future<Either<Failure, ArticleExportFile?>> exportArticle(
    Article article,
    ArticleFileFormat format, {
    bool includeMetadata = true,
    bool share = true,
  }) async {
    try {
      // Export what the device really has, not a stale list row.
      final current = await store.read(article.ref.id);
      final resolved = current.getRight().toNullable() ?? article;
      final bytes = codec.write(
        resolved,
        format,
        includeMetadata: includeMetadata,
      );
      final directory = await _exportDirectory();
      final file = File(
        '${directory.path}/${_uniqueName(directory, format.fileNameFor(resolved.title))}',
      );
      await file.writeAsBytes(bytes, flush: true);
      if (share) {
        await _share(
          XFile(file.path, mimeType: format.mimeType),
          resolved.title,
        );
      }
      return right(_exported(file));
    } on Object catch (error) {
      return left(
        Failure(
          '导出失败',
          kind: FailureKind.storage,
          code: 'local.export_failed',
          cause: error,
        ),
      );
    }
  }

  /// Writes every local article into one JSON backup and opens the share sheet.
  @override
  Future<Either<Failure, ArticleExportFile?>> exportBackup({
    bool share = true,
  }) async {
    try {
      final page = await store.list(
        query: const ArticleQuery(includeDrafts: true, limit: 200),
      );
      final articles = page.getRight().toNullable()?.items ?? const <Article>[];
      if (articles.isEmpty) {
        return left(
          const Failure(
            '还没有可备份的文章',
            kind: FailureKind.validation,
            code: 'local.backup_empty',
          ),
        );
      }
      final envelope = {
        'format': backupFormat,
        'version': backupVersion,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'articles': [for (final article in articles) article.toJson()],
      };
      final directory = await _exportDirectory();
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '')
          .split('.')
          .first;
      final file = File('${directory.path}/nowave-backup-$stamp.json');
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(envelope),
        flush: true,
      );
      if (share) {
        await _share(
          XFile(file.path, mimeType: ArticleFileFormat.json.mimeType),
          'No Wave backup',
        );
      }
      return right(_exported(file));
    } on Object catch (error) {
      return left(
        Failure(
          '备份失败',
          kind: FailureKind.storage,
          code: 'local.backup_failed',
          cause: error,
        ),
      );
    }
  }

  /// The domain's view of a written file: a path to show and a name to label.
  static ArticleExportFile _exported(File file) =>
      ArticleExportFile(path: file.path, name: file.uri.pathSegments.last);

  Future<Directory> _exportDirectory() async {
    final root = await _documentsDirectory();
    final directory = Directory('${root.path}/$exportDirectoryName');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  /// "Title.docx", "Title (2).docx", ... so two exports of the same title do
  /// not silently replace the file a share sheet may still be reading.
  static String _uniqueName(Directory directory, String name) {
    var candidate = name;
    var counter = 2;
    while (File('${directory.path}/$candidate').existsSync()) {
      final dot = name.lastIndexOf('.');
      final base = dot < 0 ? name : name.substring(0, dot);
      final extension = dot < 0 ? '' : name.substring(dot);
      candidate = '$base ($counter)$extension';
      counter += 1;
    }
    return candidate;
  }

  /// The one classification for a file error, with the stable code the UI
  /// localizes.
  static Failure fileFailure(ArticleFileException error) {
    final (message, code) = switch (error.reason) {
      ArticleFileError.unsupportedType => (
        '不支持这种文件类型',
        'local.import_unsupported_type',
      ),
      ArticleFileError.unreadable => ('文件无法读取', 'local.import_unreadable'),
      ArticleFileError.tooLarge => ('文件过大', 'local.import_too_large'),
      ArticleFileError.malformedDocx => (
        'Word 文档结构损坏',
        'local.import_malformed_docx',
      ),
      ArticleFileError.notABackup => (
        '这不是本应用写的备份',
        'local.import_not_a_backup',
      ),
      ArticleFileError.empty => ('文件里没有可导入的内容', 'local.import_empty'),
    };
    return Failure(
      message,
      kind: FailureKind.validation,
      code: code,
      cause: error.detail,
    );
  }
}
