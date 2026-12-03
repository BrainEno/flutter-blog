import 'package:belog/core/common/entities/user.dart';
import 'package:belog/core/content_source/write_scope.dart';
import 'package:belog/core/error/error_mapper.dart';
import 'package:belog/core/error/exceptions.dart';
import 'package:belog/core/error/failures.dart';
import 'package:belog/core/network/connection_checker.dart';
import 'package:belog/core/nowave/nowave_session_fence.dart';
import 'package:belog/features/user/data/datasources/user_remote_data_source.dart';
import 'package:belog/features/user/domain/entities/user_media_page.dart';
import 'package:belog/features/user/domain/repositories/user_repository.dart';
import 'package:fpdart/fpdart.dart';
import 'package:belog/core/common/entities/image_upload.dart';

class UserRepositoryImpl implements UserRepository {
  final UserRemoteDataSource remoteDataSource;
  final ConnectionChecker connectionChecker;

  const UserRepositoryImpl(this.remoteDataSource, this.connectionChecker);

  @override
  Future<Either<Failure, UserMediaPage>> getMediaLibraryPage({
    required WriteScope sessionFence,
    String? cursor,
  }) async {
    // The domain threads an opaque `WriteScope` (ADR 0010); the profile read,
    // the avatar upload and the profile write below all need a real no-wave
    // fence, which only this layer can claim from the ticket.
    final fence = NowaveSessionFence.from(sessionFence);
    try {
      if (!await connectionChecker.isConnected) {
        return left(Failure.networkOffline());
      }
      final page = await remoteDataSource.getMediaLibraryPage(
        sessionFence: fence,
        cursor: cursor,
      );
      return right(page);
    } on ServerException catch (error) {
      return left(error.toFailure());
    } catch (error) {
      return left(mapErrorToFailure(error));
    }
  }

  @override
  Future<Either<Failure, User>> editUserInfo({
    required String userId,
    required String name,
    ImageUpload? avatar,
    String? uploadedAvatarUrl,
    required String bio,
    required String website,
    required WriteScope sessionFence,
  }) async {
    // The domain threads an opaque `WriteScope` (ADR 0010); the profile read,
    // the avatar upload and the profile write below all need a real no-wave
    // fence, which only this layer can claim from the ticket.
    final fence = NowaveSessionFence.from(sessionFence);
    try {
      if (!await connectionChecker.isConnected) {
        return left(Failure.networkOffline());
      }
      // The fence is checked again after every step below: the form belongs
      // to the account that opened it, not to whoever is signed in now.
      final current = await remoteDataSource.getUserById(userId);
      var userToUpdate = current;

      if (uploadedAvatarUrl != null && uploadedAvatarUrl.isNotEmpty) {
        // A media-library selection already names an immutable server asset.
        userToUpdate = userToUpdate.copyWith(avatarUrl: uploadedAvatarUrl);
      } else if (avatar != null) {
        // A picked file needs its own asset before the profile can point at it.
        final newAvatarUrl = await remoteDataSource.uploadAvatar(
          image: avatar,
          sessionFence: fence,
        );
        userToUpdate = userToUpdate.copyWith(avatarUrl: newAvatarUrl);
      }
      userToUpdate = userToUpdate.copyWith(
        id: userId,
        name: name,
        bio: bio,
        website: website.trim(),
        updatedAt: DateTime.now(),
      );

      final userUpdated = await remoteDataSource.editUserInfo(
        userToUpdate,
        sessionFence: fence,
      );
      return right(userUpdated);
    } on ServerException catch (e) {
      return left(e.toFailure());
    } catch (e) {
      return left(mapErrorToFailure(e));
    }
  }
}
