import 'package:belog/core/error/failures.dart';
import 'package:belog/features/blog/domain/notion/notion_wire.dart';

/// One classified [Failure] for every Notion error, with the stable code the UI
/// localizes.
///
/// Lives in the domain because the settings cubit must turn a caught
/// [NotionApiException] into a message without importing `data/`
/// (`scripts/tests/test_platform_configs.py`). It maps a code to a value and
/// touches nothing else.
Failure notionFailureFor(NotionApiException error) {
  switch (error.code) {
    case NotionErrorCode.unauthorized:
      return Failure(
        'Notion 授权已失效',
        kind: FailureKind.auth,
        code: error.code,
        cause: error,
      );
    case NotionErrorCode.notFound:
      return Failure(
        '该页面或数据库未分享给此 integration',
        kind: FailureKind.validation,
        code: error.code,
        cause: error,
      );
    case NotionErrorCode.rateLimited:
      return Failure(
        'Notion 请求频率受限，请稍后重试',
        kind: FailureKind.server,
        code: error.code,
        cause: error,
      );
    case NotionErrorCode.offline:
      return Failure.networkOffline(cause: error);
    case NotionErrorCode.timeout:
      return Failure.timeout(cause: error);
    case NotionErrorCode.network:
      return Failure.networkOffline(cause: error);
    case NotionErrorCode.conflict:
      return Failure(
        'Notion 页面在此期间被修改',
        kind: FailureKind.validation,
        code: error.code,
        cause: error,
      );
    case NotionErrorCode.invalidRequest:
      return Failure(
        'Notion 拒绝了这次请求',
        kind: FailureKind.validation,
        code: error.code,
        cause: error,
      );
    default:
      return Failure(
        'Notion 请求失败',
        kind: FailureKind.server,
        code: error.code,
        cause: error,
      );
  }
}
