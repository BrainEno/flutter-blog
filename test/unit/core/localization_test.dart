import 'package:belog/core/error/error_mapper.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/l10n/failure_l10n.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/l10n/tag_l10n.dart';
import 'package:belog/core/nowave/nowave_api_client.dart';
import 'package:belog/core/theme/app_palette.dart';
import 'package:belog/core/theme/theme.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('safe server error codes survive and localize in both languages', () {
    final failure = mapErrorToFailure(
      const NowaveApiException(
        statusCode: 403,
        code: 'FORBIDDEN',
        message: 'secret account details from backend',
      ),
    );
    expect(failure.code, 'server.FORBIDDEN');
    expect(localizedFailure(zh, failure), '没有权限执行此操作');
    expect(
      localizedFailure(en, failure),
      'You do not have permission to do this',
    );
    expect(localizedFailure(en, failure), isNot(contains('secret')));
    expect(failure.cause, isNotNull);
    final presented = failure.forPresentation();
    expect(presented.cause, isNull);
    expect(presented.code, failure.code);
    expect(localizedFailure(en, presented), localizedFailure(en, failure));
  });

  test('article version conflicts use the draft-preserving guidance', () {
    const failure = Failure(
      'fallback',
      kind: FailureKind.validation,
      code: 'article.versionConflict',
    );
    expect(localizedFailure(zh, failure), zh.errorArticleVersionConflict);
    expect(localizedFailure(en, failure), en.errorArticleVersionConflict);
  });

  test('operation-specific wording retains the stable offline code', () {
    final failure = Failure(
      '无法连接到网络，关注未同步',
      kind: FailureKind.network,
      code: 'network.offline',
      l10nKey: 'follow.sync',
    );
    expect(failure.code, 'network.offline');
    expect(localizedFailure(zh, failure), '无法连接到网络，关注未同步');
    expect(
      localizedFailure(en, failure),
      'Offline — the follow was not synced',
    );
  });

  test('feed source mismatch gives an actionable localized error', () {
    const failure = Failure('文章来源已变化，请刷新后重试', code: 'feed.sourceChanged');
    expect(localizedFailure(zh, failure), zh.feedSourceChanged);
    expect(localizedFailure(en, failure), en.feedSourceChanged);
  });

  test('pagination safety failures have localized guidance', () {
    final changed = const Failure('fallback', code: 'feed.paginationChanged');
    final dense = const Failure('fallback', code: 'feed.paginationDense');
    expect(localizedFailure(zh, changed), zh.feedPaginationChanged);
    expect(localizedFailure(en, changed), en.feedPaginationChanged);
    expect(localizedFailure(zh, dense), zh.feedPaginationDense);
    expect(localizedFailure(en, dense), en.feedPaginationDense);
  });

  test(
    'unknown messages do not expose backend details or foreign fallbacks',
    () {
      final failure = Failure('secret backend text', kind: FailureKind.server);
      expect(localizedFailure(zh, failure), zh.errorServer);
      expect(localizedFailure(en, failure), en.errorServer);
      expect(localizedFailure(zh, Failure('网络错误')), '网络错误');
      expect(localizedFailure(en, Failure('网络错误')), en.errorUnknown);
    },
  );

  test('message badge copy discloses its recent-conversation scope', () {
    // The count is a lower bound, and the copy says so: the badge sums the
    // newest conversations only, so "at least" is what it may claim (#429).
    expect(zh.messagesUnreadRecentCount(5), '最近 50 个会话中至少有 5 条未读消息');
    expect(
      en.messagesUnreadRecentCount(5),
      'At least 5 unread messages in the 50 most recent conversations',
    );
    expect(zh.messagesMenuHint, contains('最近 50 个会话'));
    expect(en.messagesMenuHint, contains('50 most recent conversations'));
  });

  test('conversation deletion copy makes the global effect explicit', () {
    expect(zh.messagesDeleteBody, contains('所有参与者'));
    expect(zh.messagesDeleteBody, contains('无法撤销'));
    expect(en.messagesDeleteBody, contains('every participant'));
    expect(en.messagesDeleteBody, contains('cannot be undone'));
    expect(
      localizedFailure(
        zh,
        const Failure('fallback', code: 'messages.deleteForbidden'),
      ),
      zh.messagesDeleteForbidden,
    );
    expect(
      localizedFailure(
        en,
        const Failure('fallback', code: 'messages.deleteUnavailable'),
      ),
      en.messagesDeleteUnavailable,
    );
    expect(
      localizedFailure(
        zh,
        const Failure('fallback', code: 'messages.deleteInProgress'),
      ),
      zh.messagesDeleteInProgress,
    );
  });

  test('participant-management disclosures and failures are localized', () {
    expect(zh.messagesParticipantsHistoryWarning, contains('全部历史消息'));
    expect(zh.messagesParticipantsHistoryWarning, contains('不会因此标为未读'));
    expect(en.messagesParticipantsHistoryWarning, contains('all messages'));
    expect(
      en.messagesParticipantsHistoryWarning,
      contains('not be marked unread'),
    );
    expect(zh.messagesParticipantsRemoveBody, contains('不会被删除'));
    expect(en.messagesParticipantsRemoveBody, contains('not deleted'));
    for (final code in <String, String>{
      'messages.participantsForbidden': 'messagesParticipantsForbidden',
      'messages.participantsUnavailable': 'messagesParticipantsUnavailable',
      'messages.participantsInvalid': 'messagesParticipantsInvalid',
      'messages.participantsConflict': 'messagesParticipantsConflict',
      'messages.participantsInProgress': 'messagesParticipantsInProgress',
    }.entries) {
      final failure = Failure('fallback', code: code.key);
      final translated = switch (code.value) {
        'messagesParticipantsForbidden' => zh.messagesParticipantsForbidden,
        'messagesParticipantsUnavailable' => zh.messagesParticipantsUnavailable,
        'messagesParticipantsInvalid' => zh.messagesParticipantsInvalid,
        'messagesParticipantsConflict' => zh.messagesParticipantsConflict,
        _ => zh.messagesParticipantsInProgress,
      };
      expect(localizedFailure(zh, failure), translated);
      expect(localizedFailure(en, failure), isNot('fallback'));
    }
  });

  test(
    'locale resolution preserves English regions and uses Simplified Chinese',
    () {
      const supported = [Locale('zh'), Locale('en')];
      expect(
        resolveAppLocale([const Locale('en', 'GB')], supported),
        const Locale('en', 'GB'),
      );
      expect(
        resolveAppLocale([const Locale('zh', 'TW')], supported),
        const Locale('zh', 'CN'),
      );
      expect(
        resolveAppLocale([const Locale('ja')], supported),
        const Locale('zh', 'CN'),
      );
    },
  );

  test('built-in tags are translated without changing custom tags', () {
    expect(localizedTag(zh, '诗歌'), '诗歌');
    expect(localizedTag(en, '诗歌'), 'Poetry');
    expect(localizedTag(en, '小说'), 'Fiction');
    expect(localizedTag(en, '自定义'), '自定义');
  });

  test('theme primary text pairs meet 4.5:1 contrast', () {
    double contrast(Color a, Color b) {
      final first = a.computeLuminance();
      final second = b.computeLuminance();
      final lighter = first > second ? first : second;
      final darker = first < second ? first : second;
      return (lighter + 0.05) / (darker + 0.05);
    }

    for (final theme in [AppTheme.lightThemeMode, AppTheme.darkThemeMode]) {
      expect(
        contrast(
          theme.textTheme.bodySmall!.color!,
          theme.scaffoldBackgroundColor,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(theme.colorScheme.primary, theme.colorScheme.onPrimary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(theme.colorScheme.onSurfaceVariant, theme.colorScheme.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(theme.colorScheme.error, theme.colorScheme.surface),
        greaterThanOrEqualTo(4.5),
      );
    }
    expect(
      contrast(AppPalette.oxblood, AppPalette.paper),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(AppPalette.orange, AppPalette.ink),
      greaterThanOrEqualTo(4.5),
    );
  });
}
