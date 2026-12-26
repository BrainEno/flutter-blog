import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_export.dart';

/// A [LocalArticleExporter] that records the request and answers whatever the
/// test needs: no file system, no share sheet.
///
/// The pages hold the port rather than the class, so this is the whole point of
/// that split - a widget test can watch what the author asked for and how the
/// page reacts to a failure, without writing a byte anywhere.
class RecordingLocalArticleExporter implements LocalArticleExporter {
  RecordingLocalArticleExporter({this.file, this.failure});

  /// What the export answers with. A backup-shaped default, because most tests
  /// only care that the page reacted.
  LocalExportFile? file;

  /// When set, the export throws this instead of answering.
  Object? failure;

  /// One entry per export the author triggered, in order.
  final List<LocalExportRequest> calls = [];

  /// One entry per direct file export (such as compiled Markdown anthologies).
  final List<LocalFileExportRequest> fileCalls = [];

  @override
  Future<LocalExportFile> exportLibrary({
    required List<LocalArticle> articles,
    required LocalLibraryExportFormat format,
    required String shareTitle,
  }) async {
    calls.add(
      LocalExportRequest(
        articles: articles,
        format: format,
        shareTitle: shareTitle,
      ),
    );
    final error = failure;
    if (error != null) throw error;
    return file ??
        LocalExportFile(
          fileName: 'belog-local-backup-20261130-070502.json',
          contents: Uint8List.fromList(utf8.encode('{}')),
        );
  }

  @override
  Future<LocalExportFile> exportFile({
    required LocalExportFile file,
    required String shareTitle,
  }) async {
    fileCalls.add(LocalFileExportRequest(file: file, shareTitle: shareTitle));
    final error = failure;
    if (error != null) throw error;
    return file;
  }
}

/// What the page asked one direct file export to do.
class LocalFileExportRequest {
  const LocalFileExportRequest({required this.file, required this.shareTitle});

  final LocalExportFile file;
  final String shareTitle;
}

/// What the page asked one export to do.
class LocalExportRequest {
  const LocalExportRequest({
    required this.articles,
    required this.format,
    required this.shareTitle,
  });

  final List<LocalArticle> articles;
  final LocalLibraryExportFormat format;
  final String shareTitle;
}
