import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/local_article.dart';
import 'package:belog/features/blog/domain/entities/local_article_id.dart';
import 'package:fpdart/fpdart.dart';

/// One write to the local library: what the editor holds when it saves.
///
/// [id] is null for an article that does not exist yet. [expectedRevision] is
/// the revision the edit was made against; passing it asks the store to reject
/// the write rather than overwrite a newer one, which is what makes a delayed
/// autosave harmless after the article was edited - or deleted - elsewhere.
class LocalArticleEdit {
  const LocalArticleEdit({
    this.id,
    required this.title,
    required this.content,
    this.tags = const [],
    this.isDraft = true,
    this.expectedRevision,
  });

  final LocalArticleId? id;
  final String title;
  final String content;
  final List<String> tags;
  final bool isDraft;
  final int? expectedRevision;
}

/// The outcome of a [LocalArticleRepository.save].
enum LocalArticleSaveOutcome {
  /// The row was written; the value is the stored article.
  saved,

  /// The article is gone: a late autosave after a delete must not resurrect it.
  missing,

  /// Somebody else advanced the row first; the caller reloads instead of
  /// overwriting.
  stale,
}

/// A save that did not write, with the row as it actually stands.
class LocalArticleSaveConflict {
  const LocalArticleSaveConflict(this.outcome, this.current);

  final LocalArticleSaveOutcome outcome;

  /// The stored article, or null when the row no longer exists.
  final LocalArticle? current;
}

typedef LocalArticleSaveResult = Either<Failure, LocalArticle>;

/// The local library's port: the only way in and out of `local_articles`.
///
/// Nothing here takes a session, a fence or a token, and no method may reach
/// the network: the whole point of the local source is that it works while
/// no-wave is unreachable, expired, or never configured.
abstract interface class LocalArticleRepository {
  /// Creates an article. A blank title and a blank body is a validation
  /// failure, not an empty row: an unnamed article is unfindable later.
  Future<Either<Failure, LocalArticle>> create(LocalArticleEdit edit);

  /// Writes [edit], creating the article when [LocalArticleEdit.id] is null.
  ///
  /// A [Failure] carries a [LocalArticleSaveConflict] as its cause when the
  /// write was refused (deleted or stale) rather than when storage failed:
  /// both are "not saved", but only one should keep the editor open.
  Future<LocalArticleSaveResult> save(LocalArticleEdit edit);

  Future<Either<Failure, LocalArticle>> read(LocalArticleId id);

  /// Newest first. A non-empty [query] filters title and body, case-folded.
  Future<Either<Failure, List<LocalArticle>>> list({
    String query = '',
    int limit,
    int offset,
  });

  Future<Either<Failure, int>> count({String query});

  /// Hard-deletes one article. Local rows have no recycle bin: there is no
  /// server-side retention promise to keep, and an invisible "deleted but
  /// still here" state would be the worse lie.
  Future<Either<Failure, bool>> delete(LocalArticleId id);
}
