/// Which server-side article ordering or audience is selected.
///
/// Only [BlogFeedKind.latest] has a compatible local cache. Editorial order,
/// popularity and follow relationships cannot be reconstructed from it.
///
/// The enum lives in `core` because a source's *capabilities* are declared
/// in core and one of them is which orders this source's feed can be read
/// in: a source with a server may offer "popular", and one without may only
/// offer "latest". A feature that asked about a feed order must not have to
/// import a feature to ask (ADR 0003's layering rule: core never depends on
/// a feature).
enum BlogFeedKind { latest, featured, popular, following }

/// Every order the feed can be read in.
///
/// A constant, because a source's capabilities are constant and one of them
/// says which orders that source's feed may be read in. `values.toSet()`
/// would not do: a constant expression cannot make a method call, so the set
/// is spelled as a spread of the enum's own values and stays in step with
/// it.
const Set<BlogFeedKind> allBlogFeedKinds = {...BlogFeedKind.values};
