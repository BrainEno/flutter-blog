import 'dart:async';

import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/entities/blog.dart';
import 'package:belog/features/blog/domain/entities/blog_feed_page.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_mapping_rollup.dart';
import 'package:belog/features/blog/domain/usecases/get_all_blogs.dart';
import 'package:belog/features/blog/presentation/bloc/blog/blog_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

class _FakeGetAllBlogs implements GetAllBlogs {
  final Future<Either<Failure, List<Blog>>> Function(int page) _handler;

  _FakeGetAllBlogs(this._handler);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Either<Failure, BlogFeedPage>> call(GetAllBlogsParams params) async =>
      (await _handler(params.page)).map(
        (blogs) => BlogFeedPage(blogs: blogs, source: BlogFeedSource.network),
      );
}

class _FakeFeed implements GetAllBlogs {
  _FakeFeed(this.handler);

  final Future<Either<Failure, BlogFeedPage>> Function(GetAllBlogsParams)
  handler;

  @override
  Future<Either<Failure, BlogFeedPage>> call(GetAllBlogsParams params) =>
      handler(params);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Blog _blog(String id) => Blog(
  id: id,
  posterId: 'poster',
  title: 'title $id',
  content: 'content',
  imageUrl: '',
  tags: const [],
  updatedAt: DateTime(2024),
);

void main() {
  group('BlogBloc first page', () {
    test('emits BlogLoaded with hasReachedMax when fewer than a page '
        'comes back', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs(
          (page) async => Right([_blog('a'), _blog('b')]),
        ),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await bloc.close();
      await sub.cancel();

      expect(states.length, 2, reason: 'loading then loaded');
      expect(states[0], isA<BlogFirstPageLoading>());
      final loaded = states[1] as BlogLoaded;
      expect(loaded.blogs.map((b) => b.id), ['a', 'b']);
      expect(loaded.page, 1);
      expect(loaded.hasReachedMax, isTrue);
    });

    test('reports failure instead of pretending to load forever', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) async => Left(Failure('网络错误'))),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await bloc.close();
      await sub.cancel();

      expect(states[1], isA<BlogListFailure>());
      expect((states[1] as BlogListFailure).error, '网络错误');
    });

    test('a stale first-page response never overwrites a newer one', () async {
      // First request stays pending; the second one resolves immediately
      // with different data.
      var calls = 0;
      final slow = Completer<Either<Failure, List<Blog>>>();
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) {
          calls++;
          if (calls == 1) return slow.future;
          return Future.value(Right([_blog('new')]));
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      // Resolve the STALE request with data the UI must never see.
      slow.complete(Right([_blog('stale')]));
      await Future<void>.delayed(Duration.zero);
      await bloc.close();
      await sub.cancel();

      final loaded = states.whereType<BlogLoaded>().toList();
      expect(loaded, hasLength(1));
      expect(loaded.single.blogs.map((b) => b.id), [
        'new',
      ], reason: 'stale response must be discarded');
    });
  });

  group('BlogBloc load more', () {
    test('appends the next page and deduplicates by id', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) async {
          if (page == 1) {
            return Right(List.generate(10, (i) => _blog('a$i')));
          }
          // Page shift: a0 moved down into page 2 between the requests.
          return Right([_blog('a0'), ...List.generate(9, (i) => _blog('b$i'))]);
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await bloc.close();
      await sub.cancel();

      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.blogs.map((b) => b.id), [
        ...List.generate(10, (i) => 'a$i'),
        ...List.generate(9, (i) => 'b$i'),
      ]);
      expect(loaded.page, 2);
      // The server still returned a full page (10 rows, one duplicated), so
      // the end is not reached even though only 9 were new.
      expect(loaded.hasReachedMax, isFalse);
    });

    test('the most-saved order stops at its depth bound', () async {
      final pages = <int>[];
      final bloc = BlogBloc(
        popularMaxOffset: 20,
        getAllBlogs: _FakeFeed((params) async {
          pages.add(params.page);
          return Right(
            BlogFeedPage(
              blogs: List.generate(
                kBlogPageSize,
                (i) => _blog('${params.kind.name}${params.page}-$i'),
              ),
              source: BlogFeedSource.network,
            ),
          );
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage(kind: BlogFeedKind.popular));
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 3; i++) {
        bloc.add(const BlogLoadMore());
        await Future<void>.delayed(Duration.zero);
      }
      await bloc.close();
      await sub.cancel();

      // Offset 0, 10 and 20 are readable; 30 is past the bound and is never
      // asked for, because only a refusal could come back.
      expect(pages, [1, 2, 3]);
      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.page, 3);
      expect(loaded.hasReachedMax, isTrue);
      expect(loaded.depthLimited, isTrue);
      expect(loaded.isLoadingMore, isFalse);
    });

    test(
      'a refused most-saved page ends the list instead of a retry',
      () async {
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) async {
            if (params.page == 1) {
              return Right(
                BlogFeedPage(
                  blogs: List.generate(kBlogPageSize, (i) => _blog('a$i')),
                  source: BlogFeedSource.network,
                ),
              );
            }
            return const Left(
              Failure('Refused', code: 'server.BAD_USER_INPUT'),
            );
          }),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const BlogFetchFirstPage(kind: BlogFeedKind.popular));
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await bloc.close();
        await sub.cancel();

        expect(
          states.whereType<BlogListFailure>(),
          isEmpty,
          reason: 'a refused page is the end of the order, not an error',
        );
        final loaded = states.whereType<BlogLoaded>().last;
        expect(loaded.depthLimited, isTrue);
        expect(loaded.hasReachedMax, isTrue);
        expect(loaded.blogs, hasLength(kBlogPageSize));
      },
    );

    test(
      'a refused latest page is still an error the reader can see',
      () async {
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) async {
            if (params.page == 1) {
              return Right(
                BlogFeedPage(
                  blogs: List.generate(kBlogPageSize, (i) => _blog('a$i')),
                  source: BlogFeedSource.network,
                ),
              );
            }
            return const Left(
              Failure('Refused', code: 'server.BAD_USER_INPUT'),
            );
          }),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const BlogFetchFirstPage());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await bloc.close();
        await sub.cancel();

        expect(states.whereType<BlogListFailure>(), hasLength(1));
        expect(states.whereType<BlogLoaded>().last.depthLimited, isFalse);
      },
    );

    test('ignores load-more while another one is running', () async {
      var loadMoreCalls = 0;
      final gate = Completer<void>();
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) async {
          if (page == 1) return Right(List.generate(10, (i) => _blog('a$i')));
          loadMoreCalls++;
          await gate.future;
          return Right(List.generate(10, (i) => _blog('b$i')));
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      // Double-fire the scroll listener, like a janky scroll frame does.
      bloc.add(const BlogLoadMore());
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await bloc.close();
      await sub.cancel();

      expect(loadMoreCalls, 1, reason: 'second request must not be sent');
      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.page, 2);
    });

    test('a refresh that starts mid load-more supersedes the append', () async {
      final gate = Completer<void>();
      var calls = 0;
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) {
          calls++;
          if (calls == 1) {
            return Future.value(
              Right(List.generate(10, (i) => _blog('first$i'))),
            );
          }
          if (calls == 2) {
            return gate.future.then(
              (_) => Right(List.generate(10, (i) => _blog('stale-more$i'))),
            );
          }
          return Future.value(
            Right(List.generate(3, (i) => _blog('refresh$i'))),
          );
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      // Refresh wins the race while the load-more request is still pending.
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await bloc.close();
      await sub.cancel();

      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.blogs.map((b) => b.id), [
        'refresh0',
        'refresh1',
        'refresh2',
      ], reason: 'the stale append must be discarded');
      expect(loaded.page, 1);
      expect(loaded.hasReachedMax, isTrue);
    });

    test('empty next page marks the end', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeGetAllBlogs((page) async {
          if (page == 1) return Right(List.generate(10, (i) => _blog('a$i')));
          return const Right([]);
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await bloc.close();
      await sub.cancel();

      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.hasReachedMax, isTrue);
      expect(loaded.isLoadingMore, isFalse);
      expect(loaded.blogs, hasLength(10));
    });

    test(
      'load-more failure keeps the previous list and clears the flag',
      () async {
        final bloc = BlogBloc(
          getAllBlogs: _FakeGetAllBlogs((page) async {
            if (page == 1) return Right(List.generate(10, (i) => _blog('a$i')));
            return Left(Failure('网络中断'));
          }),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const BlogFetchFirstPage());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await bloc.close();
        await sub.cancel();

        final failure = states.whereType<BlogListFailure>().single;
        final previous = failure.previousState as BlogLoaded;
        expect(previous.blogs, hasLength(10));
        expect(previous.isLoadingMore, isFalse);
      },
    );
  });

  group('feed selection and viewer fencing', () {
    test(
      'switching feeds clears old rows and ignores an in-flight append',
      () async {
        final staleMore = Completer<Either<Failure, BlogFeedPage>>();
        final popular = Completer<Either<Failure, BlogFeedPage>>();
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) {
            if (params.kind == BlogFeedKind.popular) return popular.future;
            if (params.page == 2) return staleMore.future;
            return Future.value(
              Right(
                BlogFeedPage(
                  blogs: List.generate(10, (i) => _blog('latest$i')),
                  source: BlogFeedSource.network,
                ),
              ),
            );
          }),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const BlogFetchFirstPage());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogFetchFirstPage(kind: BlogFeedKind.popular));
        await Future<void>.delayed(Duration.zero);

        final loading = states.whereType<BlogFirstPageLoading>().last;
        expect(loading.kind, BlogFeedKind.popular);
        expect(loading.previousBlogs, isEmpty);
        popular.complete(
          Right(
            BlogFeedPage(
              blogs: [_blog('popular')],
              source: BlogFeedSource.network,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        staleMore.complete(
          Right(
            BlogFeedPage(
              blogs: [_blog('stale')],
              source: BlogFeedSource.network,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        final loaded = states.whereType<BlogLoaded>().last;
        expect(loaded.kind, BlogFeedKind.popular);
        expect(loaded.blogs.map((blog) => blog.id), ['popular']);
        await bloc.close();
        await sub.cancel();
      },
    );

    test(
      'following pagination retains its viewer and network source',
      () async {
        final requests = <GetAllBlogsParams>[];
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) async {
            requests.add(params);
            return Right(
              BlogFeedPage(
                blogs: params.page == 1
                    ? List.generate(10, (i) => _blog('followed$i'))
                    : [_blog('followed10')],
                source: BlogFeedSource.network,
              ),
            );
          }),
        );
        bloc.add(
          const BlogFetchFirstPage(kind: BlogFeedKind.following, viewerId: 'A'),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await Future<void>.delayed(Duration.zero);
        final loaded = bloc.state as BlogLoaded;
        expect(loaded.kind, BlogFeedKind.following);
        expect(loaded.viewerId, 'A');
        expect(loaded.blogs, hasLength(11));
        expect(requests.map((request) => request.kind), [
          BlogFeedKind.following,
          BlogFeedKind.following,
        ]);
        expect(requests.map((request) => request.expectedViewerId), ['A', 'A']);
        expect(requests.last.source, BlogFeedSource.network);
        await bloc.close();
      },
    );

    test(
      'sign-out clears a following feed and rejects its late response',
      () async {
        final following = Completer<Either<Failure, BlogFeedPage>>();
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) {
            if (params.kind == BlogFeedKind.following) return following.future;
            return Future.value(
              Right(
                BlogFeedPage(
                  blogs: [_blog('public')],
                  source: BlogFeedSource.network,
                ),
              ),
            );
          }),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(
          const BlogFetchFirstPage(kind: BlogFeedKind.following, viewerId: 'A'),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogViewerChanged(null));
        await Future<void>.delayed(Duration.zero);
        following.complete(
          Right(
            BlogFeedPage(
              blogs: [_blog('A-following')],
              source: BlogFeedSource.network,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final loaded = states.whereType<BlogLoaded>().last;
        expect(loaded.kind, BlogFeedKind.latest);
        expect(loaded.viewerId, isNull);
        expect(loaded.blogs.map((blog) => blog.id), ['public']);
        expect(
          states.whereType<BlogLoaded>().any(
            (state) => state.blogs.any((blog) => blog.id == 'A-following'),
          ),
          isFalse,
        );
        await bloc.close();
        await sub.cancel();
      },
    );

    test('non-latest feeds reject general cached results', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed(
          (_) async => Right(
            BlogFeedPage(
              blogs: [_blog('unscoped')],
              source: BlogFeedSource.cache,
            ),
          ),
        ),
      );
      bloc.add(const BlogFetchFirstPage(kind: BlogFeedKind.popular));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, isA<BlogListFailure>());
      expect(
        (bloc.state as BlogListFailure).failure.code,
        'feed.sourceChanged',
      );
      await bloc.close();
    });
  });

  group('feed source', () {
    test('pins cached pages until a refresh chooses a new source', () async {
      final requests = <GetAllBlogsParams>[];
      var firstPages = 0;
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          requests.add(params);
          if (params.page == 1) {
            firstPages++;
            if (firstPages == 1) {
              return Right(
                BlogFeedPage(
                  blogs: List.generate(10, (i) => _blog('cached$i')),
                  source: BlogFeedSource.cache,
                ),
              );
            }
            return Right(
              BlogFeedPage(
                blogs: [_blog('online')],
                source: BlogFeedSource.network,
              ),
            );
          }
          return Right(
            BlogFeedPage(
              blogs: [_blog('cached10')],
              source: BlogFeedSource.cache,
            ),
          );
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      final cached = states.whereType<BlogLoaded>().last;
      expect(cached.source, BlogFeedSource.cache);
      expect(cached.blogs, hasLength(11));
      expect(cached.hasReachedMax, isTrue);
      bloc.add(const BlogFetchFirstPage());
      await bloc.close();
      await sub.cancel();

      expect(requests.map((r) => r.page), [1, 2, 1]);
      expect(requests.map((r) => r.source), [null, BlogFeedSource.cache, null]);
      final refreshed = states.whereType<BlogLoaded>().last;
      expect(refreshed.source, BlogFeedSource.network);
      expect(refreshed.blogs.map((blog) => blog.id), ['online']);
    });

    test('retains the cache label while a refresh loads and fails', () async {
      final refresh = Completer<Either<Failure, BlogFeedPage>>();
      var calls = 0;
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((_) {
          calls++;
          if (calls == 1) {
            return Future.value(
              Right(
                BlogFeedPage(
                  blogs: [_blog('cached')],
                  source: BlogFeedSource.cache,
                ),
              ),
            );
          }
          return refresh.future;
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      final loading = states.whereType<BlogFirstPageLoading>().last;
      expect(loading.previousSource, BlogFeedSource.cache);
      expect(loading.previousBlogs.single.id, 'cached');
      refresh.complete(Left(Failure.networkOffline()));
      await bloc.close();
      await sub.cancel();
      final failure = states.whereType<BlogListFailure>().single;
      final previous = failure.previousState as BlogFirstPageLoading;
      expect(previous.previousSource, BlogFeedSource.cache);
      expect(previous.previousBlogs.single.id, 'cached');
    });

    test(
      'rejects a page from a different source without appending it',
      () async {
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed(
            (params) async => Right(
              BlogFeedPage(
                blogs: params.page == 1
                    ? List.generate(10, (i) => _blog('cached$i'))
                    : [_blog('online')],
                source: params.page == 1
                    ? BlogFeedSource.cache
                    : BlogFeedSource.network,
              ),
            ),
          ),
        );
        final states = <BlogState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const BlogFetchFirstPage());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await bloc.close();
        await sub.cancel();

        final failure = states.whereType<BlogListFailure>().single;
        final previous = failure.previousState as BlogLoaded;
        expect(failure.failure.code, 'feed.sourceChanged');
        expect(previous.blogs, hasLength(10));
        expect(previous.blogs.any((blog) => blog.id == 'online'), isFalse);
        expect(previous.source, BlogFeedSource.cache);
        expect(previous.isLoadingMore, isFalse);
      },
    );
  });

  group('latest feed cursor sessions', () {
    test('forwards continuation, advances it and resets on refresh', () async {
      final requests = <GetAllBlogsParams>[];
      var firstPages = 0;
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          requests.add(params);
          if (params.page == 1) {
            firstPages++;
            return Right(
              BlogFeedPage(
                blogs: List.generate(10, (i) => _blog('first-$firstPages-$i')),
                source: BlogFeedSource.network,
                nextCursor: firstPages == 1 ? 'cursor-1' : 'fresh-cursor',
              ),
            );
          }
          return Right(
            BlogFeedPage(
              blogs: List.generate(10, (i) => _blog('more-$i')),
              source: BlogFeedSource.network,
              nextCursor: 'cursor-2',
            ),
          );
        }),
      );
      final states = <BlogState>[];
      final subscription = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      expect((bloc.state as BlogLoaded).nextCursor, 'cursor-1');
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      expect((bloc.state as BlogLoaded).nextCursor, 'cursor-2');
      bloc.add(const BlogFetchFirstPage());
      await bloc.close();
      await subscription.cancel();
      expect(requests.map((p) => p.cursor), [null, 'cursor-1', null]);
      expect(requests.map((p) => p.source), [
        null,
        BlogFeedSource.network,
        null,
      ]);
      expect(states.whereType<BlogLoaded>().last.nextCursor, 'fresh-cursor');
    });

    test('feed switch ignores an in-flight old cursor response', () async {
      final pending = Completer<Either<Failure, BlogFeedPage>>();
      final requests = <GetAllBlogsParams>[];
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) {
          requests.add(params);
          if (params.kind == BlogFeedKind.popular) {
            return Future.value(
              Right(
                BlogFeedPage(
                  blogs: [_blog('popular')],
                  source: BlogFeedSource.network,
                  nextCursor: 'not-valid-for-popular',
                ),
              ),
            );
          }
          if (params.page == 1) {
            return Future.value(
              Right(
                BlogFeedPage(
                  blogs: List.generate(10, (i) => _blog('first-$i')),
                  source: BlogFeedSource.network,
                  nextCursor: 'old-cursor',
                ),
              ),
            );
          }
          return pending.future;
        }),
      );
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogFetchFirstPage(kind: BlogFeedKind.popular));
      await Future<void>.delayed(Duration.zero);
      pending.complete(
        Right(
          BlogFeedPage(
            blogs: [_blog('stale')],
            source: BlogFeedSource.network,
            nextCursor: 'stale-cursor',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final loaded = bloc.state as BlogLoaded;
      expect(loaded.kind, BlogFeedKind.popular);
      expect(loaded.blogs.map((b) => b.id), ['popular']);
      expect(loaded.nextCursor, isNull);
      expect(requests[1].cursor, 'old-cursor');
      expect(requests[2].cursor, isNull);
      await bloc.close();
    });

    test('never forwards a cursor from a cached feed', () async {
      final requests = <GetAllBlogsParams>[];
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          requests.add(params);
          return Right(
            BlogFeedPage(
              blogs: params.page == 1
                  ? List.generate(10, (i) => _blog('cached-$i'))
                  : [_blog('cached-end')],
              source: BlogFeedSource.cache,
              nextCursor: 'must-not-leave-cache',
            ),
          );
        }),
      );
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      expect((bloc.state as BlogLoaded).nextCursor, isNull);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      expect(requests.last.source, BlogFeedSource.cache);
      expect(requests.last.cursor, isNull);
      await bloc.close();
    });

    test(
      'dense pagination keeps previous results and does not signal the end',
      () async {
        final bloc = BlogBloc(
          getAllBlogs: _FakeFeed((params) async {
            if (params.page == 1) {
              return Right(
                BlogFeedPage(
                  blogs: List.generate(10, (i) => _blog('first-$i')),
                  source: BlogFeedSource.network,
                  nextCursor: 'cursor',
                ),
              );
            }
            return const Left(Failure('refresh', code: 'feed.paginationDense'));
          }),
        );
        bloc.add(const BlogFetchFirstPage());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const BlogLoadMore());
        await Future<void>.delayed(Duration.zero);
        final failure = bloc.state as BlogListFailure;
        final previous = failure.previousState as BlogLoaded;
        expect(failure.failure.code, 'feed.paginationDense');
        expect(previous.blogs, hasLength(10));
        expect(previous.hasReachedMax, isFalse);
        expect(previous.isLoadingMore, isFalse);
        expect(previous.nextCursor, 'cursor');
        await bloc.close();
      },
    );
  });

  group('what the source says about its own columns', () {
    NotionMappingFinding report(String field, String name, int rows) {
      return NotionMappingFinding(
        issue: NotionPropertyIssue(
          field: field,
          name: name,
          problem: NotionPropertyProblem.wrongType,
          foundType: 'checkbox',
        ),
        rows: rows,
      );
    }

    test('a first page hands the counted columns to the list', () async {
      // The reminder needs the count on the state, not on the page: the reader
      // keeps scrolling, and the notice is about the list they are looking at.
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          return Right(
            BlogFeedPage(
              blogs: List.generate(kBlogPageSize, (i) => _blog('a$i')),
              source: BlogFeedSource.network,
              mappingFindings: [report('date', 'Published', 3)],
              incompleteReason: 'row_limit_exceeded',
            ),
          );
        }),
      );
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      await bloc.close();

      final loaded = bloc.state as BlogLoaded;
      expect(loaded.mappingFindings, hasLength(1));
      expect(loaded.mappingFindings.single.field, 'date');
      expect(loaded.mappingFindings.single.rows, 3);
      expect(loaded.incompleteReason, 'row_limit_exceeded');
    });

    test('the next page adds rows to the same line', () async {
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          return Right(
            BlogFeedPage(
              blogs: List.generate(
                kBlogPageSize,
                (i) => _blog('p${params.page}-$i'),
              ),
              source: BlogFeedSource.network,
              mappingFindings: [report('date', 'Published', params.page)],
            ),
          );
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      await bloc.close();
      await sub.cancel();

      // One line, counted over both pages - the alternative is a report that
      // grows a paragraph every time the reader scrolls (ADR 0016).
      final loaded = states.whereType<BlogLoaded>().last;
      expect(loaded.mappingFindings, hasLength(1));
      expect(loaded.mappingFindings.single.rows, 3);
    });

    test('a copy of the state keeps the report it is showing', () async {
      // `isLoadingMore` flips through copyWith, and a notice that vanished for
      // the length of one request would flash on every scroll.
      final bloc = BlogBloc(
        getAllBlogs: _FakeFeed((params) async {
          return Right(
            BlogFeedPage(
              blogs: List.generate(kBlogPageSize, (i) => _blog('a$i')),
              source: BlogFeedSource.network,
              mappingFindings: [report('date', 'Published', 3)],
              incompleteReason: 'row_limit_exceeded',
            ),
          );
        }),
      );
      final states = <BlogState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const BlogFetchFirstPage());
      await Future<void>.delayed(Duration.zero);
      bloc.add(const BlogLoadMore());
      await Future<void>.delayed(Duration.zero);
      final loading = states.whereType<BlogLoaded>().firstWhere(
        (state) => state.isLoadingMore,
      );
      await bloc.close();
      await sub.cancel();

      expect(loading.mappingFindings, hasLength(1));
      expect(loading.incompleteReason, 'row_limit_exceeded');
    });
  });
}
