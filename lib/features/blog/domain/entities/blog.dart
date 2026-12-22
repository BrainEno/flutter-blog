import 'package:belog/core/content_source/article_ref.dart';
import 'package:belog/core/content_source/content_source.dart';
import 'package:belog/features/blog/domain/authoring/article_markdown.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/entities/article_revision.dart';
import 'package:belog/features/blog/domain/entities/category_ref.dart';

/// Published blog article.
///
/// Pure Dart domain entity: it must stay free of persistence and UI framework
/// annotations. Mapping to remote rows and the SQLite cache lives in the data
/// layer (`BlogModel` and `sqlite_blog_cache.dart`).
class Blog {
  /// Public identifier used for addressing: the article's slug on the
  /// no-wave backend (`GET /articles/:slug`, likes, deep links). The
  /// server's internal UUID is [BlogModel.articleId] in the data layer and
  /// is only needed for update requests.
  final String id;

  /// Stable server work ID when the source can prove it. This is not the
  /// public slug and is never an authorization claim. Older/unknown sources
  /// leave it null; authoring must additionally validate owner and locale and
  /// fetch the exact edition under the current session fence.
  String? get authoringArticleId => null;

  /// Which source this article came from.
  ///
  /// The id alone does not answer "which article is this": a Notion page id
  /// and a no-wave slug are different things, and the cache, the reading
  /// history and the router all have to be able to tell them apart. The
  /// no-wave backend is the default because it is what every existing row
  /// came from.
  final ContentSourceId source;

  /// Server work revision captured from the same response as this article.
  ///
  /// It is deliberately an opaque string value, not a timestamp or a locally
  /// incremented counter. Null means this source cannot authorize a safe edit.
  ArticleRevision? get authoringRevision => null;

  /// The article's identity, as the source names it.
  ///
  /// The public slug is the id; the server's own work id and the revision it
  /// was read at travel with it when the source can prove them. One value
  /// answers "which article is this" for the cache, the history, the drafts
  /// and the router alike, so no two layers can disagree about it.
  ArticleRef get ref => ArticleRef(
    source: source,
    id: id,
    serverId: authoringArticleId,
    revision: authoringRevision?.value,
  );

  final String title;
  final String content;

  /// The summary the server returned with this row, for display only; empty
  /// when the source had none.
  ///
  /// It is either the excerpt the author wrote (a Notion `Excerpt`, a summary
  /// typed on the web) or one the server cut from the opening because the
  /// author left it blank - `articleExcerpt` tells the two apart. Writes never
  /// read it: an edit uses the data layer's fresh `serverSummary`.
  final String summary;

  /// Structured server body for read-only rendering, or null for the
  /// app's legacy Markdown format. An unsupported document is explicit.
  final ArticleDocument? document;

  /// The body as the traditional editor edits it, or null when the server
  /// document cannot be shown as editable text without losing anything.
  ///
  /// A legacy body (no [document]) is already the editor's Markdown, with the
  /// cover beside it. A structured document is rendered to the same dialect
  /// and only offered when parsing it back gives the identical blocks.
  late final EditableArticleBody? editableBody = switch (document) {
    null => EditableArticleBody(markdown: content, coverUrl: imageUrl),
    final ArticleDocument structured => editableBodyOf(structured),
  };

  final String posterId;
  final String imageUrl;
  final List<String> tags;
  final DateTime updatedAt;

  /// The explicit authoring or publication date carried by the source's own
  /// date field (for example, a Notion `Date` column), or null when the source
  /// had none.
  ///
  /// Kept apart from [updatedAt], which falls back to server or page
  /// modification timestamps when no date column is set. Copying or writing
  /// back an article reads this field so a modification stamp is never
  /// laundered into an authoring date.
  final DateTime? authoredAt;

  /// Author display fields, resolved from the joined profile when available.
  final String? posterName;
  final String? posterAvatar;

  /// The server edition this body came from (`zh-CN`, `zh-TW` or `en`), or
  /// an empty string when the source could not say.
  ///
  /// An article id is a *work*; `(id, locale)` is one of its translations, and
  /// the same slug can answer in more than one language. A write has to name
  /// the edition it means: the server treats an omitted `locale` on
  /// `PUT /articles/:articleId` as `zh-CN`, so echoing the *current* content
  /// language instead of this value would rewrite the wrong translation.
  /// Empty means unknown (an older cache row, a legacy local draft); callers
  /// that must not guess fall back to the content language and say so.
  final String locale;

  /// The categories the server last said this article belongs to, with the
  /// names it rendered for this row's content language.
  ///
  /// Every article response joins the taxonomy (`serializeRestArticle` adds a
  /// `categories` array of `{id, slug, name, description}`), so a reader does
  /// not have to fetch the catalog to say where an article sits. Names are
  /// per language: this list describes *this edition*, not the article.
  ///
  /// Categories are editorial structure (ADR 0016): the desk may only choose
  /// among existing ones, never invent one. An empty list means "the server
  /// said it has none", not "unknown".
  final List<CategoryRef> categories;

  /// The same categories as ids - what an article write names (`categoryIds`).
  ///
  /// Derived, never stored beside [categories], so the editor and the reader
  /// cannot disagree about which categories an article has. A ref that was
  /// built from an id alone (a cache row written before names were kept) has
  /// an empty slug and name; the reader skips those because they cannot be
  /// opened, and the editor keeps showing them as the ids they are.
  List<String> get categoryIds => [
    for (final category in categories) category.id,
  ];

  /// True only for the viewer's own server-side draft. Drafts never appear on
  /// public pages or in the shared cache; they are visible through the
  /// account-scoped "my articles" list, and saving one from the editor
  /// publishes it.
  final bool isDraft;

  Blog({
    required this.id,
    required this.title,
    required this.content,
    this.summary = '',
    required this.posterId,
    required this.imageUrl,
    required this.tags,
    required this.updatedAt,
    this.authoredAt,
    this.document,
    this.posterName,
    this.posterAvatar,
    this.isDraft = false,
    this.locale = '',
    this.source = ContentSourceId.nowave,
    List<String>? categoryIds,
    List<CategoryRef>? categories,
  }) : categories = List.unmodifiable(
         categories ??
             [
               for (final id in categoryIds ?? const <String>[])
                 CategoryRef(id: id, slug: '', name: ''),
             ],
       );
}
