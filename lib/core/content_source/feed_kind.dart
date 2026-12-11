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
