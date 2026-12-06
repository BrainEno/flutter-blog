/// What a tag and a category share: the slug the server addresses them by
/// and the name a reader sees.
///
/// The two are different things - a tag is addressed by the name an article
/// stores and has to be resolved to its slug, a category is addressed by its
/// slug directly - but once they have been resolved they are the same kind
/// of thing, and the browsing page does the same thing with both. Naming
/// that is what lets the two browsers share one implementation (#428).
///
/// The interface is deliberately two fields wide. A category also carries a
/// server id and a description, and a tag carries neither; the browsing
/// page needs the address and the label, and anything more would be one
/// axis's detail leaking into the other.
abstract interface class TaxonomyRef {
  /// The server-generated slug. Opaque: the client cannot derive it.
  String get slug;

  /// The display name in the content language the request asked for.
  String get name;
}
