/// A holder of text that has not reached the disk yet.
///
/// ADR 0012 makes "the unsaved text is on the disk" a precondition of a
/// backend switch: a switch changes what the app is talking to, and text
/// that was only in a controller would go with it. Every editor that holds
/// unsaved text registers here, and the switch asks them all to write before
/// anything else happens.
///
/// A failed write blocks the switch. Losing a paragraph is worse than not
/// switching, and the reader can always try again.
abstract interface class PendingBufferWriter {
  /// Writes every unsaved buffer to its local slot.
  ///
  /// Answers whether the write succeeded. False blocks a backend switch.
  Future<bool> flushPendingBuffers();
}

/// The writers registered with the app.
class PendingBufferWriters {
  final List<PendingBufferWriter> _writers = [];

  /// The writers currently registered.
  List<PendingBufferWriter> get writers => List.unmodifiable(_writers);

  /// Registers [writer]; a writer registered twice is registered once.
  void register(PendingBufferWriter writer) {
    if (!_writers.contains(writer)) _writers.add(writer);
  }

  /// Removes [writer]; a writer that was never registered is ignored.
  void unregister(PendingBufferWriter writer) => _writers.remove(writer);

  /// Writes every registered buffer.
  ///
  /// Every writer is asked, even after one of them failed: each holds text
  /// that would be lost otherwise, and a failed write does not make the
  /// others' writes pointless. The answer is false when any of them failed,
  /// which blocks the backend switch (ADR 0012).
  Future<bool> flushAll() async {
    var flushed = true;
    for (final writer in List<PendingBufferWriter>.of(_writers)) {
      try {
        if (!await writer.flushPendingBuffers()) flushed = false;
      } catch (_) {
        flushed = false;
      }
    }
    return flushed;
  }
}
