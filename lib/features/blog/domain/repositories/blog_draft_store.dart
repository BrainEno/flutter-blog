import 'package:belog/features/blog/domain/entities/blog_draft.dart';

/// Local drafts are scoped to an account and an article ID, or null for a
/// new article. Implementations must also separate different API backends.
/// This port deliberately does not depend on the storage implementation.
abstract interface class BlogDraftStore {
  Future<BlogDraft?> load(String? blogId, {required String userId});

  /// The newest draft this account wrote under a *different* namespace, for the
  /// same article - with the namespace it was written under.
  ///
  /// This is the only cross-namespace read this port allows, and it is
  /// deliberately not folded into [load]: scoping every query is the
  /// isolation ADR 0002 exists for, and a launch that points at another
  /// backend must not start editing (or overwriting) rows that belong to that
  /// other scope. Surfacing the text for an explicit, opt-in copy is what keeps
  /// a source switch from losing work; making [load] cross-namespace would buy
  /// that by removing the isolation. The result is also filtered by [userId]
  /// because a draft whose owner is unknown is not this person's to read, and
  /// the account id is the only ownership evidence a draft row carries.
  Future<OtherBackendDraft?> newestDraftFromOtherBackend(
    String? blogId, {
    required String userId,
  });

  Future<void> save(BlogDraft draft);

  /// Insert [draft] only while this namespace has no draft for that scope yet,
  /// returning whether it was written.
  ///
  /// [save] overwrites, which is right for an auto-save and wrong for a
  /// recovery: text the author typed after the prompt appeared is theirs, not
  /// the incoming copy's. Implementations must write under their own namespace,
  /// so a recovered row belongs to this scope from then on and the original
  /// stays where it was (ADR 0002's rule for cross-source copies).
  ///
  /// Like [save], this assigns [BlogDraft.id] to the row written *here*: after
  /// a successful copy the draft no longer describes the foreign row, and a
  /// later cleanup through it touches only this namespace's row.
  Future<bool> saveIfAbsent(BlogDraft draft);

  /// Delete only the exact snapshot (scope, id, timestamp and content). Used
  /// for recovery choices and for best-effort post-publish cleanup.
  Future<bool> discardIfUnchanged(BlogDraft draft);

  /// Whether pre-account-scoping drafts exist. Their ownership is unknown;
  /// this does not grant access to their content or assign them to an account.
  Future<bool> hasUnclaimedDrafts();

  /// Deletes only this account's drafts for [blogId], optionally strictly
  /// before [olderThan]. Timestamp cutoffs alone cannot prove a row has not
  /// changed; publish cleanup uses [discardIfUnchanged] instead.
  Future<int> deleteDraftsFor(
    String? blogId, {
    required String userId,
    DateTime? olderThan,
  });
}

/// A draft, plus the namespace that owns it, found outside the caller's scope.
///
/// The namespace travels with the row because the prompt has to say *where* the
/// text came from: "another backend" is not a fact an author can act on when a
/// device has held more than one. The value is a storage key - an origin, or the
/// local namespace - and never a credential.
class OtherBackendDraft {
  const OtherBackendDraft({required this.draft, required this.backend});

  final BlogDraft draft;

  /// The namespace [draft] was written under, which is by construction not the
  /// namespace of the store that returned it.
  final String backend;
}
