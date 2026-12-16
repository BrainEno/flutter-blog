import 'package:belog/features/blog/data/notion/notion_write_blocks.dart';
import 'package:belog/features/blog/domain/entities/article_document.dart';
import 'package:belog/features/blog/domain/notion/notion_article_mapper.dart';
import 'package:belog/features/blog/domain/notion/notion_write_account.dart';
import 'package:belog/features/blog/domain/notion/notion_write_plan.dart';
import 'package:belog/features/blog/presentation/notion/write_account_words.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The write account's sentences, checked as behaviour.
///
/// A confirmation screen's text is the thing a reader agrees to, so it is tested
/// like a promise rather than like styling: every line of an account must arrive
/// as a sentence in both catalogs, the two option answers must not collapse into
/// one wording, and no line may leak an app key where a reader expects a name.
final _zh = lookupAppLocalizations(const Locale('zh'));
final _en = lookupAppLocalizations(const Locale('en'));

/// True for text carrying at least one Han character.
bool _hasHan(String text) => RegExp(r'[一-鿿]').hasMatch(text);

void main() {
  const table = <String, String>{
    'Page': 'title',
    'Date': 'date',
    'Tags': 'multi_select',
    'Excerpt': 'rich_text',
    'Rank': 'number',
    'People': 'people',
  };
  const options = <String, Set<String>>{
    'Tags': {'诗歌', '小说'},
  };
  const map = NotionPropertyMap(
    date: 'Date',
    tags: 'Tags',
    summary: 'Excerpt',
    author: 'People',
  );

  ArticleTextBlock quote(String id, String attribution) => ArticleTextBlock(
    id: id,
    kind: ArticleTextKind.quote,
    text: '引文',
    runs: const [ArticleInlineRun(text: '引文')],
    attribution: attribution,
  );

  NotionWriteAccount account({
    required NotionWriteContent content,
    Map<String, String> columns = table,
    Map<String, Set<String>> columnOptions = options,
    NotionPropertyMap propertyMap = map,
    List<ArticleBlock> blocks = const [],
    NotionWriteIntent intent = NotionWriteIntent.update,
  }) {
    final plan = planNotionArticleWrite(
      content: content,
      columnTypes: columns,
      columnOptions: columnOptions,
      map: propertyMap,
    );
    return NotionWriteAccount.from(
      content: content,
      plan: plan,
      blocks: blocks,
      body: blocks.isEmpty ? null : notionBlockChildren(blocks: blocks),
      intent: intent,
    );
  }

  final clean = account(
    content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
  );

  group('every account line arrives as a sentence', () {
    // One account that touches as many reasons as it can, so the loop below is a
    // real sweep of the switch and not a sample.
    final busy = account(
      // A slug too: the read-only column refuses a value it is given and skips a
      // slot the article left empty, so without one this fixture silently stops
      // covering the reason it exists to exercise.
      content: const NotionWriteContent(
        title: '一首诗',
        slug: 'yi-shou',
        tags: ['散文'],
        authorName: 'Brain Eno',
        summary: '关于春天',
      ),
      // `Tags` is a selecting column on purpose. A `rich_text` one is a writable
      // tags column - the tags go out joined with a comma - so this fixture would
      // have refused nothing at all there and the sweep would have quietly covered
      // one reason less than its comment claims.
      columns: const {
        'Page': 'title',
        'Tags': 'multi_select',
        'Excerpt': 'rich_text',
        'People': 'people',
        'Slug': 'formula',
        'Missing': 'status',
      },
      columnOptions: const {},
      propertyMap: const NotionPropertyMap(
        tags: 'Tags',
        summary: 'Excerpt',
        author: 'People',
        slug: 'Slug',
        date: 'Absent',
      ),
      blocks: [quote('q1', '某处'), quote('q2', '某处')],
    );

    test('in both catalogs', () {
      for (final l10n in [_zh, _en]) {
        final lines = [
          notionWriteHeadline(l10n, busy),
          notionWriteCost(l10n, busy),
          ...notionWriteCarriedLines(l10n, busy),
          ...notionWriteMissingLines(l10n, busy),
        ];
        expect(lines, isNotEmpty);
        for (final line in lines) {
          expect(line.trim(), isNotEmpty, reason: line);
        }
      }
    });

    test('and the busy account really covered more than the clean one', () {
      // If a future reason fails to reach a sentence, this test is the one that
      // notices: a wording file that silently returns nothing for a new reason is
      // how a confirmation screen ends up showing a blank line.
      expect(busy.items.length, greaterThan(clean.items.length));
      expect(busy.blocked.length, greaterThan(1));
      expect(busy.degraded, isNotEmpty);
    });
  });

  group('the headline', () {
    test('names the decision the reader is making', () {
      expect(notionWriteHeadline(_zh, clean), _zh.notionWriteHeadlineUpdate);
      expect(
        notionWriteHeadline(
          _zh,
          account(
            content: const NotionWriteContent(title: '一首诗'),
            intent: NotionWriteIntent.create,
          ),
        ),
        _zh.notionWriteHeadlineCreate,
      );
      // Unknown is its own sentence in both languages, and it is not the update
      // one: the screen must not read as a change to an existing row.
      final unknown = notionWriteHeadline(
        _zh,
        account(
          content: const NotionWriteContent(title: '一首诗'),
          intent: NotionWriteIntent.unknown,
        ),
      );
      expect(unknown, _zh.notionWriteHeadlineUnknown);
      expect(unknown, isNot(_zh.notionWriteHeadlineUpdate));
    });

    test('says which dead end, because they are fixed in different places', () {
      final noTitle = account(
        content: const NotionWriteContent(title: '一首诗'),
        columns: const {'Excerpt': 'rich_text'},
        propertyMap: const NotionPropertyMap(summary: 'Excerpt'),
      );
      expect(
        notionWriteHeadline(_zh, noTitle),
        _zh.notionWriteStopNoTitleColumn,
      );

      // The table has a title column, so it *can* be addressed - and the map
      // points the article's name at a number column, so there is nothing left to
      // put in it. A table that can be addressed and has nothing to receive is a
      // different dead end from a table with no title column, and the reader fixes
      // it in the article rather than in the settings.
      final nothing = account(
        content: const NotionWriteContent(title: '一首诗'),
        propertyMap: const NotionPropertyMap(title: 'Rank'),
        columnOptions: const {},
      );
      expect(nothing.canWrite, isFalse);
      expect(
        notionWriteHeadline(_zh, nothing),
        _zh.notionWriteStopNothingToWrite,
      );
      expect(
        notionWriteHeadline(_en, nothing),
        isNot(_en.notionWriteStopNoTitleColumn),
      );
    });
  });

  group('the cost line', () {
    test('carries the text count for a short body', () {
      final cost = notionWriteCost(_zh, clean);
      // The number of characters is in the sentence, and a body that fits in one
      // append is not described in batches: there is no batch to talk about.
      expect(cost, contains('${clean.richTextUnits}'));
      expect(cost, isNot(contains('批')));
      expect(notionWriteCost(_en, clean), isNot(_hasHan));
    });

    test('mentions the batches once the body has to be cut up', () {
      final big = account(
        content: const NotionWriteContent(title: '一首诗'),
        blocks: [
          for (var i = 0; i < 101; i++)
            ArticleTextBlock(
              id: 'p$i',
              kind: ArticleTextKind.paragraph,
              text: '第 $i 段',
              runs: [ArticleInlineRun(text: '第 $i 段')],
            ),
        ],
      );
      expect(big.bodyChunks, hasLength(2));

      final cost = notionWriteCost(_zh, big);
      expect(cost, contains('${big.blocksSent}'));
      expect(cost, contains('批'));
      // The English line must not answer with Chinese, and the Chinese line must
      // not answer with English - the same leak check the export sheet's copy uses.
      expect(_hasHan(cost), isTrue);
      expect(_hasHan(notionWriteCost(_en, big)), isFalse);
    });
  });

  group('the two option answers stay two sentences', () {
    test('because their cures are different', () {
      final neverRead = account(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
        columnOptions: const {},
      );
      final unknownWord = account(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
      );

      for (final l10n in [_zh, _en]) {
        final a = notionWriteItemSentence(l10n, neverRead.blocked.single);
        final b = notionWriteItemSentence(l10n, unknownWord.blocked.single);
        expect(a, isNot(b));
        expect(a, contains('Tags'));
        // The never-read one sends the reader back to the table; the other one
        // points at the tag they typed. If either sentence stops saying so, this
        // distinction is decoration and the enum split should go with it.
        expect(a, anyOf(contains('读'), contains('read')));
      }
    });
  });

  group('no line leaks an app key', () {
    test('the slots a write reports all have names', () {
      // The reason `notionFieldLabel` grew title/author/image/body: a confirmation
      // that says "tags: …" in a Chinese build is a string the reader cannot place,
      // and the fallback exists only for fields no screen is meant to show.
      final wide = account(
        content: const NotionWriteContent(
          title: '一首诗',
          tags: ['散文'],
          authorName: 'Brain Eno',
          summary: '关于春天',
        ),
        columns: const {
          'Page': 'title',
          'Tags': 'rich_text',
          'People': 'people',
          'Excerpt': 'number',
        },
        columnOptions: const {},
        propertyMap: const NotionPropertyMap(
          tags: 'Tags',
          author: 'People',
          summary: 'Excerpt',
        ),
        blocks: const [
          ArticleTextBlock(
            id: 'h',
            kind: ArticleTextKind.heading,
            text: '章',
            runs: [ArticleInlineRun(text: '章')],
            level: 4,
          ),
        ],
      );

      final lines = [
        ...notionWriteCarriedLines(_zh, wide),
        ...notionWriteMissingLines(_zh, wide),
      ];
      expect(lines, isNotEmpty);
      for (final leaked in [
        'title',
        'author',
        'image',
        'body',
        'tags',
        'date',
      ]) {
        expect(
          lines.where(
            (line) =>
                line.startsWith('$leaked：') || line.startsWith('$leaked:'),
          ),
          isEmpty,
          reason: '$leaked reached a reader as an app key',
        );
      }
    });

    test('the picture says both halves of what happened to it', () {
      final linked = notionWriteItemSentence(
        _zh,
        const NotionAccountItem(
          kind: NotionAccountItemKind.image,
          field: 'image',
          state: NotionAccountItemState.degraded,
          why: NotionAccountWhy.imageNotWritable,
          count: 3,
        ),
      );
      expect(linked, _zh.notionWriteWhyImageLinked(3));
      expect(linked, contains('3'));

      final none = notionWriteItemSentence(
        _zh,
        const NotionAccountItem(
          kind: NotionAccountItemKind.image,
          field: 'image',
          state: NotionAccountItemState.blocked,
          why: NotionAccountWhy.imageNotWritable,
        ),
      );
      expect(none, _zh.notionWriteWhyImageNotWritten);
      expect(none, isNot(linked));
    });
  });

  group('两个动词各有自己的标题与按钮', () {
    // The headline switch already knew about a create; what it did not know was that the
    // sheet's *title* and the *button* were single strings saying "write it back". A create
    // has no row to write back to, so those two lines would have been the only sentences on
    // the screen still promising a different write than the one being consented to - and
    // the heading is the one line a reader is guaranteed to read.
    final updating = account(
      content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
    );
    final creating = account(
      content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
      intent: NotionWriteIntent.create,
    );

    test('改行的还是那句写回', () {
      expect(notionWriteTitle(_zh, updating), _zh.notionWriteBackTitle);
      expect(
        notionWriteConfirmLabel(_zh, updating),
        _zh.notionWriteConfirmAction,
      );
      expect(notionWriteTitle(_en, creating), isNot(_en.notionWriteBackTitle));
    });

    test('新建的不是', () {
      expect(notionWriteTitle(_zh, creating), _zh.notionWriteBackTitleCreate);
      expect(
        notionWriteConfirmLabel(_zh, creating),
        _zh.notionWriteConfirmCreateAction,
      );
      // And the Chinese catalog answers in Chinese: the ARB gate checks keys and
      // placeholders, and a zh value typed in English passes every one of them.
      expect(
        RegExp(
          r'[\u4e00-\u9fff]',
        ).hasMatch(notionWriteConfirmLabel(_zh, creating)),
        isTrue,
      );
    });

    test('说不准意图的约定不许假装成写回', () {
      // `unknown` is a third answer, and the sender refuses to send it. A screen that
      // defaulted it to "write it back" would be showing the most dangerous of the three
      // shapes the calmest words.
      final guessing = account(
        content: const NotionWriteContent(title: '一首诗', tags: ['诗歌']),
        intent: NotionWriteIntent.unknown,
      );
      expect(
        notionWriteTitle(_zh, guessing),
        isNot(_zh.notionWriteBackTitleCreate),
      );
      expect(
        notionWriteConfirmLabel(_zh, guessing),
        isNot(_zh.notionWriteConfirmCreateAction),
      );
    });
  });

  group('the missing list', () {
    test('drops the title dead end, which is already the headline', () {
      final noTitle = account(
        content: const NotionWriteContent(title: '一首诗'),
        columns: const {'Excerpt': 'rich_text'},
        propertyMap: const NotionPropertyMap(summary: 'Excerpt'),
      );

      expect(
        notionWriteMissingLines(
          _zh,
          noTitle,
        ).where((line) => line == _zh.notionWriteStopNoTitleColumn),
        isEmpty,
      );
      // The refusals that are not the headline are still listed, so the reader sees
      // what a fixed map would have carried.
      expect(notionWriteMissingLines(_zh, noTitle), isNotEmpty);
    });

    test('puts the refusals before the changes', () {
      final mixed = account(
        content: const NotionWriteContent(title: '一首诗', tags: ['散文']),
        columnOptions: const {},
        blocks: [quote('q', '某处')],
      );
      final lines = notionWriteMissingLines(_zh, mixed);
      final firstDegraded = lines.indexOf(_zh.notionWriteWhyAttribution(1));
      final firstBlocked = lines.indexWhere(
        (line) => line.contains('Tags') || line.contains('选项'),
      );
      expect(firstBlocked, greaterThanOrEqualTo(0));
      expect(firstDegraded, greaterThan(firstBlocked));
    });
  });
}
