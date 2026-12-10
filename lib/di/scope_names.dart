/// The names of the container's disposable scopes.
///
/// They live here rather than in the files that open them, because the
/// *order* of the scopes is a contract and both ends of it need to name the
/// same string:
///
/// * the **remote** scope holds one origin's layer - the session, the client
///   and every module that talks to the backend;
/// * the **notion** scope holds one workspace's layer - the transport and
///   the registrations that read its pages.
///
/// GetIt keeps its scopes in a stack and resolves a type from the innermost
/// one outwards, so the scope that is pushed last is the one whose
/// registrations win. The workspace therefore has to sit **on top of** the
/// remote scope: the app reads the workspace while it is open, and the
/// backend again once it is closed - with the backend's own session still
/// signed in underneath, because a source switch is not a sign-out.
///
/// A file that opens a scope and a file that drops it have to agree about
/// that order, and neither of them may import the other to find out: the
/// remote scope drops the workspace scope, and the workspace scope checks
/// that the remote scope is the one underneath it. The names are here so
/// neither import is needed.
library;

/// The scope that holds one origin's remote layer.
const String kRemoteScopeName = 'remote';

/// The scope that holds one Notion workspace's layer.
const String kNotionScopeName = 'notion';
