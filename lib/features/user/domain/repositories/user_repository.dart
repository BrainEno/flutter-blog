import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/features/user/domain/entities/user_media_page.dart';
import 'package:fpdart/fpdart.dart';
import 'package:belog/core/common/entities/image_upload.dart';

abstract class UserRepository {
  /// Reads one page of the signed-in user's own uploaded media.
  ///
  /// The cursor is opaque. [sessionFence] binds every page to the scope that
  /// opened the picker, so a session switch cannot expose another account's
  /// library.
  Future<Either<Failure, UserMediaPage>> getMediaLibraryPage({
    required WriteScope sessionFence,
    String? cursor,
  });

  /// Edits profile display data (name, bio, website, avatar).
  ///
  /// The e-mail address is not part of the editable profile: the backend
  /// offers no e-mail or password change endpoint yet (gap G2, see
  /// docs/supabase-to-nowave-migration.md), so those operations are not
  /// offered at all.
  ///
  /// [sessionFence] is the scope the form was opened with. Saving spans a profile
  /// read, an avatar upload and the profile write, so the same scope is carried
  /// across all three: a form opened by account A must not write into account B
  /// after a switch (#104).
  Future<Either<Failure, User>> editUserInfo({
    required String userId,
    required String name,
    ImageUpload? avatar,
    String? uploadedAvatarUrl,
    required String bio,
    required String website,
    required WriteScope sessionFence,
  });
}
