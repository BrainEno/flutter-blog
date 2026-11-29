import 'package:belog/features/blog/domain/entities/article.dart';
import 'package:belog/features/blog/domain/sources/article_source.dart';

/// The shapes a Notion response is parsed into.
///
/// They live in `domain/` although they mirror a wire format, because the
/// converters that turn them into Markdown (`domain/notion/notion_blocks.dart`)
/// and into an `Article` (`domain/notion/notion_article_mapper.dart`) are
/// domain code, and a domain file may not import `data/`
/// (`scripts/tests/test_platform_configs.py`). They carry no HTTP, no token and
/// no client: only what a page and a block *are*, plus the `fromJson` that
/// reads one. `NotionApiClient` re-exports this file, so callers in `data/`
/// import one library.

/// Who the token acts as.
class NotionIdentity {
  const NotionIdentity({required this.botId, required this.workspaceName});

  final String? botId;
  final String workspaceName;
}

/// A data source reference (what older Notion versions called "a database").
class NotionDataSourceRef {
  const NotionDataSourceRef({
    required this.id,
    required this.title,
    this.databaseId,
  });

  final String id;
  final String title;
  final String? databaseId;

  ArticleRemoteLink get remote => ArticleRemoteLink(
    source: ArticleSourceId.notion,
    id: id,
  );
}

/// One page of a data source query.
class NotionQueryPage {
  const NotionQueryPage({
    required this.pages,
    required this.hasMore,
    this.nextCursor,
    this.incompleteReason,
  });

  final List<NotionPage> pages;
  final bool hasMore;
  final String? nextCursor;

  /// `request_status.incomplete_reason`: the answer may omit rows. Shown to
  /// the author rather than presented as "that is everything".
  final String? incompleteReason;

  /// True only when the server promised there is nothing more and did not
  /// report an incomplete answer.
  bool get isComplete => !hasMore && incompleteReason == null;
}

class NotionBodyWrite {
  const NotionBodyWrite({required this.removed, required this.added});

  final int removed;
  final int added;
}

/// The parts of a Notion page this app reads.
class NotionPage {
  const NotionPage({
    required this.id,
    required this.properties,
    this.url,
    this.lastEditedTime,
    this.coverUrl,
    this.coverExpiresAt,
    this.inTrash = false,
  });

  final String id;

  /// Raw property values, keyed by property name. Mapping them to article
  /// fields is `NotionArticleMapper`'s job, not this parser's: the same page
  /// means different things under different schemas.
  final Map<String, Object?> properties;
  final String? url;
  final DateTime? lastEditedTime;
  final String? coverUrl;

  /// When [coverUrl] stops opening, for a Notion-hosted (signed) cover.
  final DateTime? coverExpiresAt;
  final bool inTrash;

  ArticleRef get ref => ArticleRef(
    source: ArticleSourceId.notion,
    id: ArticleRef.normalizeId(ArticleSourceId.notion, id),
  );

  /// The opaque revision used for conflict detection.
  String? get revision => lastEditedTime?.toUtc().toIso8601String();

  factory NotionPage.fromJson(Map<String, Object?> json) {
    final properties = json['properties'];
    final cover = json['cover'];
    return NotionPage(
      id: (json['id'] as String?)?.replaceAll('-', '') ?? '',
      properties: properties is Map
          ? properties.cast<String, Object?>()
          : const {},
      url: json['url'] as String?,
      lastEditedTime: DateTime.tryParse(
        json['last_edited_time'] as String? ?? '',
      ),
      coverUrl: cover is Map
          ? (cover['external']?['url'] as String?) ??
                (cover['file']?['url'] as String?)
          : null,
      coverExpiresAt: cover is Map && cover['file'] is Map
          ? DateTime.tryParse(
              (cover['file'] as Map)['expiry_time'] as String? ?? '',
            )
          : null,
      inTrash: json['in_trash'] == true || json['archived'] == true,
    );
  }
}

/// One child block.
class NotionBlock {
  const NotionBlock({
    required this.id,
    required this.type,
    this.data = const {},
    this.hasChildren = false,
  });

  final String id;
  final String type;

  /// The block's own payload (the value under [type]).
  final Map<String, Object?> data;
  final bool hasChildren;

  factory NotionBlock.fromJson(Map<String, Object?> json) {
    final type = json['type'] as String? ?? 'unsupported';
    final payload = json[type];
    return NotionBlock(
      id: json['id'] as String? ?? '',
      type: type,
      data: payload is Map ? payload.cast<String, Object?>() : const {},
      hasChildren: json['has_children'] == true,
    );
  }
}

class NotionChildBlocks {
  const NotionChildBlocks({required this.blocks, required this.complete});

  final List<NotionBlock> blocks;

  /// False when [NotionApiClient.blockChildren] stopped at its own bound.
  final bool complete;
}
