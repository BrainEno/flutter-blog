import 'package:belog/features/blog/domain/entities/reading_audience.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reading audience: whose history a row belongs to.
///
/// The contract is small but load-bearing: an account's rows and the
/// device's rows are *different rows*, and the difference has to survive a
/// sign-out (the account's go, the device's stay) and a switch of account
/// (one account's must not answer for another's).
void main() {
  group('the account audience', () {
    test('is filed under the account id', () {
      final audience = ReadingAudience.account('ann');

      expect(audience.key, 'ann');
      expect(audience.isDevice, isFalse);
      expect(audience.isAccount('ann'), isTrue);
      expect(audience.isAccount('bo'), isFalse);
    });

    test('needs an account id', () {
      // A row filed under an empty key would belong to nobody and could
      // never be shown again.
      expect(() => ReadingAudience.account(''), throwsArgumentError);
      expect(() => ReadingAudience.account('   '), throwsArgumentError);
    });

    test('two accounts with the same id are the same audience', () {
      expect(ReadingAudience.account('ann'), ReadingAudience.account('ann'));
      expect(
        ReadingAudience.account('ann').hashCode,
        ReadingAudience.account('ann').hashCode,
      );
      expect(
        ReadingAudience.account('ann'),
        isNot(ReadingAudience.account('bo')),
      );
    });
  });

  group('the device audience', () {
    test('is not an account', () {
      expect(ReadingAudience.device.isDevice, isTrue);
      expect(ReadingAudience.device.isAccount('ann'), isFalse);
      expect(ReadingAudience.device, isNot(ReadingAudience.account('ann')));
    });

    test('is filed under a key no server would issue', () {
      // The key sits in the same column as the account ids, so it has to be
      // something an account id cannot be.
      expect(ReadingAudience.device.key, deviceAudienceKey);
      expect(ReadingAudience.device.key, isNotEmpty);
      expect(deviceAudienceKey, contains('device'));
    });

    test('is one audience, not one per reader', () {
      expect(ReadingAudience.device, ReadingAudience.device);
      expect(ReadingAudience.device.hashCode, ReadingAudience.device.hashCode);
    });
  });
}
