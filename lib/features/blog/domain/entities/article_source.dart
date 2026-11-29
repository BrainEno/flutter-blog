/// Which content store an article came from.
///
/// The identity of an article is only unique *within* a source: a no-wave
/// public id is a slug the server hands out, a local id is a UUID this device
/// generated, and a future Notion page id is a third shape. Keeping the source
/// next to the id is what stops one store's row from being addressed - or
/// overwritten - through another store's key (docs/adr/0002).
enum ArticleSource {
  /// Articles this device wrote itself (`local_articles` in SQLite).
  local,

  /// Articles the no-wave `apps/api` backend serves.
  noWave,
}

/// The source a row belongs to, spelled out for storage and diagnostics.
///
/// These values are stored and compared; renaming one is a schema decision,
/// not a cosmetic one.
extension ArticleSourceWire on ArticleSource {
  String get wireName => switch (this) {
    ArticleSource.local => 'local',
    ArticleSource.noWave => 'no-wave',
  };
}
