import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_write_outcome.dart';

/// Turning this app's article blocks into the body Notion would receive.
///
/// The result type was always a domain type ([NotionBlocksWrite] reports the
/// children *and* every loss the mapping took); only the function lived below the
/// line, because the same file that builds Notion's JSON has to decide what a
/// heading becomes. That left the write-back with a choice it could not make
/// honestly: either build the agreement without the body - which is what 第十一
/// 片 shipped - or have the presentation layer import a data file, which is the
/// one rule that keeps the mapping reviewable.
///
/// This port is the narrow way out. It exists so a screen can be shown **the same
/// request list the sender will walk**: a body of ninety paragraphs is a price in
/// requests, and a price the author was never shown is a promise nobody made.
/// The mapping is pure and deterministic, so the agreement built here and the
/// payload rebuilt at send time from the same [blocks] cannot drift - which is why
/// no mapped payload travels through the domain signature (ADR 0016's argument,
/// applied to the write side).
///
/// Deliberately not on this port: the erase. Notion's append adds blocks to a page;
/// it does not remove the ones already there, and this app has no delete verb yet.
/// An entry point that "wrote the body back" onto a page that already had
/// paragraphs would leave the author's page holding the article twice, and no
/// confirmation screen can make that into what they asked for.
abstract interface class NotionBlockMapper {
  /// [blocks] as Notion would receive them, with every loss the mapping took.
  ///
  /// [webBaseUrl] resolves a relative image address; null lets the mapper use the
  /// configured site address.
  NotionBlocksWrite map({
    required List<ArticleBlock> blocks,
    String? webBaseUrl,
  });
}
