import 'dart:typed_data';

import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion_import/notion_bundle.dart';
import 'package:belog/features/blog/domain/notion_import/notion_import_plan.dart';
import 'package:fpdart/fpdart.dart';

// The bundle moved next door; re-exported so every existing consumer of
// `notion_import.dart` keeps seeing it without learning a second path.
export 'package:belog/features/blog/domain/notion_import/notion_bundle.dart';

enum NotionImportAction { create, update, skip, refused, failed }

class NotionImportIssue {
  const NotionImportIssue({required this.code, required this.detail});
  final String code;
  final String detail;
}

class NotionImportPage {
  const NotionImportPage({
    required this.title,
    required this.locale,
    required this.action,
    required this.detail,
    required this.issues,
    this.externalId = '',
    this.slug = '',
    this.articleId,
  });
  final String title;
  final String externalId;
  final String slug;
  final String? articleId;
  final String locale;
  final NotionImportAction action;
  final String detail;
  final List<NotionImportIssue> issues;
}

class NotionImportReport {
  const NotionImportReport({
    required this.applied,
    required this.pages,
    this.omittedPages = 0,
    this.plan,
  });
  final bool applied;

  /// Present only on a validated dry run; never shown in the report.
  final NotionImportPlan? plan;

  /// The server can omit invalid linked editions from the page report.
  final int omittedPages;
  final List<NotionImportPage> pages;
  int count(NotionImportAction action) =>
      pages.where((p) => p.action == action).length;
  bool get canApply =>
      !applied &&
      plan != null &&
      pages.any(
        (p) =>
            p.action == NotionImportAction.create ||
            p.action == NotionImportAction.update,
      );
}

abstract interface class NotionImportRepository {
  Future<Either<Failure, NotionImportReport>> submit({
    required NotionBundle bundle,
    required bool apply,
    required WriteScope sessionFence,
    NotionImportPlan? plan,
  });

  /// Uploads one image of a Notion export to the author's media library and
  /// returns its stable address, for the page that uses it to link to.
  Future<Either<Failure, String>> uploadImage({
    required Uint8List bytes,
    required String contentType,
    required WriteScope sessionFence,
  });
}
