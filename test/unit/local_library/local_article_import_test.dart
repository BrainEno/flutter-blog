import 'package:belog/core/error/failures.dart';
import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_article_codec.dart';
import 'package:belog/features/local_library/domain/local_article_import.dart';
import 'package:belog/features/local_library/domain/local_article_repository.dart';
import 'package:fpdart/fpdart.dart';
import 'package:flutter_test/flutter_test.dart';

final _stored = DateTime.utc(2026, 11, 30, 7, 5, 2);
final _now = DateTime(2026, 11, 29, 8, 30);

LocalArticle _article({
  String id = 'local:0123456789abcdef',
  String title = '离线写的稿子',
  String body = '正文一段。',
  String summary = '',
  List<String> tags = const [],
  String? folder,
  DateTime? updatedAt,
  int revision = 0,
}) => LocalArticle(
  id: id,
  title: title,
  body: body,
  summary: summary,
  tags: tags,
  folder: folder,
  createdAt: _stored,
  updatedAt: updatedAt ?? _stored,
  revision: revision,
);

/// The device library, as the writer would see it: id-keyed, with the store's
/// two refusals - a taken id and a stale revision.
class _Library implements LocalArticleRepository {
  _Library([List<LocalArticle> articles = const []]) {
    for (final article in articles) {
      byId[article.id] = article;
    }
  }

  final Map<String, LocalArticle> byId = {};
  final List<String> calls = [];

  /// What the last `commit` was fenced by, so the test can assert the import
  /// used the revision the preview saw instead of the file's or the latest.
  int? lastExpectedRevision;

  /// Set to fail the next create with a conflict, as a row created while the
  /// preview was open would.
  bool failNextCreate = false;

  @override
  Future<Either<Failure, LocalArticle>> create(LocalArticle article) async {
    calls.add('create:${article.id}');
    if (failNextCreate || byId.containsKey(article.id)) {
      return left(
        Failure(
          'Local article was changed elsewhere',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.conflict,
        ),
      );
    }
    byId[article.id] = article;
    return right(article);
  }

  @override
  Future<Either<Failure, LocalArticle>> commit(
    LocalArticle article, {
    required int expectedRevision,
    DateTime? absorbsAutosaveSavedAtOrBefore,
  }) async {
    calls.add('commit:${article.id}');
    lastExpectedRevision = expectedRevision;
    final current = byId[article.id];
    if (current == null) {
      return left(
        Failure(
          'Local article no longer exists',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.notFound,
        ),
      );
    }
    if (current.revision != expectedRevision) {
      return left(
        Failure(
          'Local article was changed elsewhere',
          kind: FailureKind.validation,
          code: LocalArticleFailureCodes.conflict,
        ),
      );
    }
    final saved = article.copyWith(revision: expectedRevision + 1);
    byId[article.id] = saved;
    return right(saved);
  }

  @override
  Future<Either<Failure, List<LocalArticle>>> list({
    String? folder,
    String? query,
  }) async {
    calls.add('list');
    return right(byId.values.toList());
  }

  @override
  Future<Either<Failure, LocalArticle?>> get(String id) async =>
      right(byId[id]);

  @override
  Future<Either<Failure, void>> delete(String id) async {
    calls.add('delete:$id');
    byId.remove(id);
    return right(null);
  }

  @override
  Future<Either<Failure, void>> putAutosave(LocalAutosave autosave) async =>
      right(null);

  @override
  Future<Either<Failure, LocalAutosave?>> getAutosave(String id) async =>
      right(null);
}

LocalArticleBackup _backup(List<LocalArticle> articles) =>
    LocalArticleCodec.decodeBackup(
      LocalArticleCodec.encodeBackup(articles, _now),
    );

void main() {
  group('buildLocalArticleImportPlan', () {
    test('sorts the file into add, update and unchanged', () {
      final library = _Library([
        _article(id: 'local:same', title: '没变', body: '一样的正文'),
        _article(
          id: 'local:different',
          title: '设备上的版本',
          body: '设备上的正文',
          revision: 4,
        ),
      ]);
      final plan = buildLocalArticleImportPlan(
        backup: _backup([
          _article(id: 'local:same', title: '没变', body: '一样的正文'),
          _article(id: 'local:different', title: '文件里的版本', body: '文件里的正文'),
          _article(id: 'local:new', title: '设备上还没有的'),
        ]),
        current: library.byId.values.toList(),
      );

      expect(plan.added, 1);
      expect(plan.updated, 1);
      expect(plan.unchanged, 1);
      expect(plan.writesAnything, isTrue);
      // The device copy rides along on the update row: its revision is the
      // condition the write is fenced by, so losing it here would lose the
      // whole protection.
      final update = plan.entries.singleWhere(
        (e) => e.kind == LocalArticleImportKind.update,
      );
      expect(update.existing?.revision, 4);
      expect(update.incoming.title, '文件里的版本');
    });

    test('the same title twice is two articles, not one rename', () {
      // 「按 id 比对，不按标题」是这份计划里最容易写错的一行：同名在编辑器里是
      // 合法状态，按标题匹配会把一次导入变成一次覆盖。
      final plan = buildLocalArticleImportPlan(
        backup: _backup([
          _article(id: 'local:a', title: '同题'),
          _article(id: 'local:b', title: '同题'),
        ]),
        current: [_article(id: 'local:a', title: '同题', body: '旧正文')],
      );
      // 两行都按自己的 id 判：`local:a` 在设备上被改过 → update，`local:b` 设备上
      // 没有 → add。要是按标题配对，`local:b` 会被读成「同题已存在」而整行丢掉。
      expect(plan.added, 1);
      expect(plan.updated, 1);
      expect(plan.unchanged, 0);
    });

    test('only the authored fields count as content', () {
      // revision 与时间戳描述的是这台设备上的历史，不是正文：把它们算进比较，
      // 每一次导入都会显示成「有改动」。
      final plan = buildLocalArticleImportPlan(
        backup: _backup([_article(id: 'local:x')]),
        current: [
          _article(
            id: 'local:x',
            updatedAt: DateTime.utc(2020, 1, 1),
            revision: 9,
          ),
        ],
      );
      expect(plan.unchanged, 1);
      expect(plan.writesAnything, isFalse);
    });

    test('tag order is content', () {
      final plan = buildLocalArticleImportPlan(
        backup: _backup([
          _article(id: 'local:x', tags: const ['flutter', 'dart']),
        ]),
        current: [
          _article(id: 'local:x', tags: const ['dart', 'flutter']),
        ],
      );
      expect(plan.updated, 1);
    });

    test('a folder is content, and null differs from an empty one', () {
      final plan = buildLocalArticleImportPlan(
        backup: _backup([
          _article(id: 'local:x', folder: 'essays'),
          _article(id: 'local:y'),
        ]),
        current: [
          _article(id: 'local:x'),
          _article(id: 'local:y', folder: ''),
        ],
      );
      expect(plan.updated, 2);
    });
  });

  group('applyLocalArticleImport', () {
    test('writes only what the plan named', () async {
      final library = _Library([
        _article(id: 'local:same', title: '没变', body: '一样的正文'),
      ]);
      final report = await applyLocalArticleImport(
        plan: buildLocalArticleImportPlan(
          backup: _backup([
            _article(id: 'local:same', title: '没变', body: '一样的正文'),
            _article(id: 'local:new', title: '新的'),
          ]),
          current: library.byId.values.toList(),
        ),
        repository: library,
      );

      expect(report.clean, isTrue);
      expect(report.added, 1);
      expect(report.unchanged, 1);
      expect(report.updated, 0);
      // 一次「没变」的行如果被写成 commit，设备上那条的 revision 就会白涨一格，
      // 下一次真正的保存会撞冲突。
      expect(library.calls, ['create:local:new']);
    });

    test('an update is fenced by the revision the preview saw', () async {
      final library = _Library([
        _article(id: 'local:x', title: '设备版', revision: 7),
      ]);
      await applyLocalArticleImport(
        plan: buildLocalArticleImportPlan(
          backup: _backup([_article(id: 'local:x', title: '文件版')]),
          current: library.byId.values.toList(),
        ),
        repository: library,
      );
      expect(library.lastExpectedRevision, 7);
      expect(library.byId['local:x']?.title, '文件版');
      expect(library.byId['local:x']?.revision, 8);
    });

    test('a row that moved while the sheet is open is refused', () async {
      // 预览到确认之间作者可能又改了一次。这里必须停下来交还给人：自动重读
      // revision 再写一次，就是把「确认」环节删掉。
      final library = _Library([
        _article(id: 'local:x', title: '设备版', revision: 7),
      ]);
      final plan = buildLocalArticleImportPlan(
        backup: _backup([_article(id: 'local:x', title: '文件版')]),
        current: [library.byId['local:x']!],
      );
      library.byId['local:x'] = library.byId['local:x']!.copyWith(
        title: '作者又改了一次',
        revision: 8,
      );

      final report = await applyLocalArticleImport(
        plan: plan,
        repository: library,
      );
      expect(report.clean, isFalse);
      expect(report.updated, 0);
      expect(report.failures.single.code, LocalArticleFailureCodes.conflict);
      expect(library.byId['local:x']?.title, '作者又改了一次');
    });

    test('an add whose id appeared later becomes a conflict', () async {
      final library = _Library();
      library.failNextCreate = true;
      final report = await applyLocalArticleImport(
        plan: buildLocalArticleImportPlan(
          backup: _backup([_article(id: 'local:x')]),
          current: const [],
        ),
        repository: library,
      );
      expect(report.added, 0);
      expect(report.failures.single.code, LocalArticleFailureCodes.conflict);
    });

    test('a file round-trips into a half-known library', () async {
      // 整条链：写文件 → 读文件 → 计划 → 落库。单独测每一环都能过，串起来才发现
      // 编解码丢字段或计划误判，才是导入真正的验收条件。
      final written = [
        _article(id: 'local:one', title: '第一篇', body: '正文一', tags: ['a']),
        _article(id: 'local:two', title: '第二篇', body: '正文二'),
        _article(id: 'local:three', title: '第三篇', body: '正文三'),
      ];
      final file = LocalArticleCodec.encodeBackup(written, _now);

      final device = _Library([
        // 设备上这篇被继续改过：导入应当换成文件里的版本，并先报出 update。
        _article(id: 'local:two', title: '第二篇（设备上改过）', body: '旧'),
        // 这篇不在文件里，必须活着。
        _article(id: 'local:mine', title: '设备上独有的', body: '别碰'),
      ]);
      final plan = buildLocalArticleImportPlan(
        backup: LocalArticleCodec.decodeBackup(file),
        current: device.byId.values.toList(),
      );
      expect(plan.added, 2);
      expect(plan.updated, 1);
      expect(plan.unchanged, 0);

      final report = await applyLocalArticleImport(
        plan: plan,
        repository: device,
      );
      expect(report.clean, isTrue);
      expect(report.added, 2);
      expect(report.updated, 1);
      expect(device.byId.keys, containsAll(['local:one', 'local:mine']));
      expect(device.byId['local:two']?.title, '第二篇');
      expect(device.byId['local:one']?.tags, ['a']);
      expect(device.byId['local:one']?.updatedAt, _stored);
    });

    test('a file that fails its checksum never reaches the plan', () {
      final file = LocalArticleCodec.encodeBackup([
        _article(id: 'local:one'),
      ], _now).replaceFirst('local:one', 'local:0ne');
      expect(
        () => buildLocalArticleImportPlan(
          backup: LocalArticleCodec.decodeBackup(file),
          current: const [],
        ),
        throwsA(isA<LocalArticleFormatException>()),
      );
    });
  });
}
