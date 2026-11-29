import 'dart:math';

/// The pattern a locally generated article id must have: a lowercase UUID.
final RegExp _localArticleIdPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// A local article's own identifier.
///
/// It is minted on the device, never derived from the title and never handed to
/// the no-wave backend: a slug a server invented and a UUID this device
/// invented must not be interchangeable, because either one used against the
/// other store is a write to the wrong article rather than a typo.
///
/// The value type keeps that distinction in the types instead of in a comment:
/// [LocalArticle.id] cannot hold a slug, and [LocalArticleId.generate] is the
/// only producer, so an id cannot be forged from user input either.
class LocalArticleId {
  /// Checks and wraps an untrusted [value].
  ///
  /// Throws [FormatException] for anything that is not a locally minted UUID,
  /// which is how a corrupted or hand-edited row shows up: at the boundary,
  /// not as a wrong-article write later.
  LocalArticleId.parse(this.value) {
    if (!isWellFormed(value)) {
      throw FormatException('Not a local article id: "$value"');
    }
  }

  /// Mints a new id from the operating system's random source.
  ///
  /// `Random.secure()` rather than `Random()`: two colliding ids would make
  /// one article's autosave overwrite another's, and a seeded generator is how
  /// two installs end up with the same sequence.
  factory LocalArticleId.generate() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return LocalArticleId.parse(
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}',
    );
  }

  /// Wraps a value that storage or a test already produced.
  ///
  /// Use [LocalArticleId.parse] for anything arriving from outside the app -
  /// a route parameter, a pasted id - where the shape is a claim to check.
  const LocalArticleId(this.value);

  /// The stored form: the primary key of `local_articles`.
  final String value;

  /// Whether [value] has the shape this device mints.
  static bool isWellFormed(String value) =>
      _localArticleIdPattern.hasMatch(value);

  @override
  bool operator ==(Object other) =>
      other is LocalArticleId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}
