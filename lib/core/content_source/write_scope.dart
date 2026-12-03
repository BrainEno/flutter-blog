/// The "on whose behalf" token a write carries, as the domain sees it.
///
/// A domain signature that names a concrete source's session type is that source
/// written into the layer meant to be source-neutral (ADR 0010): it says only
/// the no-wave backend can ever serve this method, and it makes every future
/// source add a parallel signature instead of issuing its own token. So the
/// domain threads this value and reads nothing from it - which is not a
/// limitation of the type, it is the point: *what* a scope identifies
/// (an account and a session generation for one source, a workspace and a
/// connection epoch for another) is that source's own business, and its data
/// layer claims its type back at its boundary.
///
/// Deliberately empty. A marker with no members cannot be satisfied by
/// structural typing, so a caller has to be handed a scope issued by a source -
/// `Object` would let anything through, and a `String` would let a typo through.
///
/// Equality is the one question the domain may ask a scope, and every source has
/// to answer it deliberately (ADR 0010, 补记 3): "is this the same scope?" is what a
/// cached grant, preview or plan re-checks before it acts, and only the issuing
/// source knows what its identity model makes that mean. A class that never
/// overrides `==` falls back to identity, which fails closed - a stored plan
/// then refuses to act rather than acting on behalf of whoever holds an
/// equivalent-looking object now. That asymmetry is intentional: a scope whose
/// equality was forgotten costs a rejected operation, not a mis-attributed one.
abstract interface class WriteScope {}
