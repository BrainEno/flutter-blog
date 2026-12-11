import 'package:belog/core/content_source/article_provenance.dart';
import 'package:belog/features/local_library/domain/article_provenance_store.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_copy.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:uuid/uuid.dart';

/// Copies another source's article into this device's library.
///
/// The copier answers from two tables - `local_articles` through the repository,
/// and `article_provenance` through the store - and asks neither source for
/// anything. That is the whole point of taking an [ArticleCopyDraft] instead of
/// an article: whoever reads the page owns the reading, and this class owns the
/// decision about the device's own rows. A copier that fetched the source itself
/// would be reading whichever source was *active* at the time, which is how an
/// article on screen and a row on disk end up belonging to different servers.
///
/// The clock and the id generator are injectable for the same reason the editor
/// cubit carries one: a copy's timestamps are the device's own, and a test that
/// cannot pin them cannot assert them.
class LocalLibraryCopier implements LocalArticleCopier {
  LocalLibraryCopier({
    required LocalArticleRepository repository,
    required ArticleProvenanceStore provenance,
    DateTime Function()? clock,
    String Function()? newId,
  }) : _repository = repository,
       _provenance = provenance,
       _now = clock ?? DateTime.now,
       _newId = newId ?? _deviceArticleId;

  final LocalArticleRepository _repository;
  final ArticleProvenanceStore _provenance;
  final DateTime Function() _now;
  final String Function() _newId;

  @override
  Future<LocalArticleCopyPlan> plan(
    ArticleCopyDraft draft, {
    String? folder,
  }) async {
    final record = await _provenance.copyRecordOf(
      origin: draft.origin,
      originNamespace: draft.originNamespace,
    );
    // The row the record names, if it is still there. `get` answers null for a
    // deleted article and a failure for a storage problem; both mean the same
    // thing to a copy plan - there is nothing to compare against - and the write
    // that follows is where a storage problem is allowed to speak up.
    final existing = record == null ? null : await _rowNamed(record);
    return buildLocalArticleCopyPlan(
      draft: draft,
      provenance: record,
      existing: existing,
      now: _now(),
      newId: _newId,
      folder: folder,
    );
  }

  @override
  Future<LocalArticleCopyReport> apply({
    required ArticleCopyDraft draft,
    required LocalArticleCopyPlan plan,
    String? folder,
  }) => applyLocalArticleCopy(
    plan: plan,
    repository: _repository,
    provenance: _provenance,
    draft: draft,
    now: _now(),
  );

  Future<LocalArticle?> _rowNamed(ArticleProvenance record) async {
    final found = await _repository.get(record.localArticleId);
    return found.fold<LocalArticle?>(
      (failure) => null,
      (article) => article,
    );
  }

  static String _deviceArticleId() =>
      LocalArticleIds.fromRandomHex(const Uuid().v4().replaceAll('-', ''));
}
