import 'package:belog/core/storage/database_busy_retry.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// Carries the text a real failure arrives with.
///
/// Through `NativeDatabase.createInBackground` the sqlite3 exception crosses an
/// isolate boundary and arrives re-wrapped, so what survives is the message -
/// which is exactly what [isDatabaseBusy] is written against, and why these
/// fixtures are strings rather than constructed exceptions. The concurrency
/// family (`test/concurrency/`) checks the same predicate against a real one.
class _Failure implements Exception {
  const _Failure(this.text);

  final String text;

  @override
  String toString() => text;
}

const _busyTexts = [
  'SqliteException(5): while executing, database is locked, '
      'SQL logic error (code 5)',
  'SqliteException(6): database table is locked',
  'Error 5: SQLITE_BUSY database is locked',
];

/// The storage errors a retry cannot fix: a schema problem, an unusable path,
/// a full disk. Retrying these only delays the message the user needs, so the
/// predicate has to leave them alone.
const _permanentTexts = [
  'SqliteException(1): while executing, table publish_queue already exists, '
      'SQL logic error (code 1)',
  'SqliteException(14): unable to open database file',
  'SqliteException(13): unable to delete/close file due to full disk',
];

void main() {
  test('every busy shape launches see is classified as busy', () {
    for (final text in _busyTexts) {
      expect(
        isDatabaseBusy(_Failure(text)),
        isTrue,
        reason: '认不出这条，启动页就会把"稍等"讲成"安装坏了"：$text',
      );
    }
  });

  test('a permanent storage failure is not classified as busy', () {
    for (final text in _permanentTexts) {
      expect(
        isDatabaseBusy(_Failure(text)),
        isFalse,
        reason: '这一类重试只是把坏消息推迟：$text',
      );
    }
  });

  test('the retry loop retries only what it can wait out', () async {
    var attempts = 0;
    await expectLater(
      retryWhileDatabaseBusy<void>(
        () async {
          attempts++;
          throw const _Failure('SqliteException(14): unable to open database');
        },
        maxRetries: 3,
        initialDelay: Duration.zero,
      ),
      throwsA(isA<_Failure>()),
    );
    expect(attempts, 1, reason: '非暂时错误一次就抛：多跑三次只是让启动慢一点，不会让它成功');
  });

  test('a launch that waits long enough gets through', () async {
    var attempts = 0;
    final value = await retryWhileDatabaseBusy<String>(
      () async {
        attempts++;
        if (attempts < 3) {
          throw const _Failure('database is locked');
        }
        return 'opened';
      },
      maxRetries: 4,
      initialDelay: Duration.zero,
    );

    expect(value, 'opened');
    expect(attempts, 3, reason: '前两次撞锁，第三次赶上锁被放开');
  });

  test('the budget is spent and the last error is what surfaces', () async {
    var attempts = 0;
    await expectLater(
      retryWhileDatabaseBusy<void>(
        () async {
          attempts++;
          throw _Failure('database is locked (attempt $attempts)');
        },
        maxRetries: 2,
        initialDelay: Duration.zero,
      ),
      // `predicate` 没有 reason 参数（CI 的 analyze 就是这么红的）；`having`
      // 自带描述位，失败时会把实际文本打出来，比"真假"有用。
      throwsA(
        isA<_Failure>().having(
          (error) => error.text,
          '放弃时报的应该是最后一次失败，不是第一次的旧文本',
          contains('attempt 3'),
        ),
      ),
    );
    expect(attempts, 3, reason: 'maxRetries 数的是重试次数：初次 + 2 = 3 次尝试');
  });

  test('the launch path is the only opener in the app', () {
    // `AppDatabase.open` hands back a handle without having opened anything, so
    // a caller that uses it directly gets its failure wherever the first query
    // happens to be. Only the launch path - which probes, retries and closes on
    // failure - may hold that lazy constructor.
    final offenders = [
      for (final file in dartFilesUnder('lib'))
        if (file.path.replaceAll(r'\', '/') !=
            'lib/core/storage/app_database.dart')
          for (final line in file.readAsLinesSync())
            if (line.trimLeft().startsWith('AppDatabase.open(') ||
                line.contains(' = AppDatabase.open(') ||
                line.contains('await AppDatabase.open('))
              '${file.path}: $line',
    ];

    expect(
      offenders,
      isEmpty,
      reason: '绕过 openForLaunch 的打开会把启动期错误推到某个页面上：\n${offenders.join('\n')}',
    );
  });
}
