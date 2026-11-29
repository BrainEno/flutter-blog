import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';

/// The author a local article carries when it is rendered through [Blog].
///
/// A local article has no poster record. The id is a stable marker rather than
/// an empty string so a reader of the code - and a test - can tell "this came
/// from this device" apart from "the server sent no author".
const String localArticleAuthorId = 'local';

/// Views [article] through the shared article model, for read-only rendering.
///
/// This is a one-way view over the fields the reader already knows how to show;
/// it is not an adapter for writing. The two fields that authorize a write stay
/// null: a mapped local article has no server work id and no server revision,
/// so it cannot address an update on no-wave even by accident.
/// `test/unit/blog/local_article_mapper_test.dart` pins that.
Blog localArticleToBlog(LocalArticle article) => Blog(
  id: article.id.value,
  title: article.title,
  content: article.content,
  tags: List.of(article.tags),
  updatedAt: article.updatedAt,
  isDraft: article.isDraft,
  posterId: localArticleAuthorId,
  imageUrl: '',
);
