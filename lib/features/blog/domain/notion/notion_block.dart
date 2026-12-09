/// One Notion block, with the children the app read for it.
///
/// Notion's blocks nest: a page is a list of blocks, and a block can hold
/// more blocks. The wire shape says so with a `has_children` flag, and the
/// children themselves arrive from another request.
///
/// This type is the domain's own answer to that shape: the data layer reads
/// the children and hands them over already attached, and the converter below
/// never has to know that a page body costs one request per level. It also
/// keeps the wire map at arm's length - the converter reads the fields it
/// knows and says so when it meets one it does not.
class NotionBlock {
  const NotionBlock({required this.raw, this.children = const []});

  /// The block as Notion wrote it.
  final Map<String, dynamic> raw;

  /// The blocks inside this one, already read.
  final List<NotionBlock> children;

  /// The block's type, as Notion names it.
  ///
  /// `paragraph`, `heading_1`, `bulleted_list_item`, `code` and so on. A
  /// block with no type is `unknown`: the shape is what the converter keys
  /// off, so a missing one has to be a name it can say out loud.
  String get type {
    final value = raw['type'];
    if (value is String && value.isNotEmpty) return value;
    return 'unknown';
  }

  /// The payload of this block's type.
  ///
  /// Notion puts the type's own fields under a key named after the type:
  /// `{"type": "paragraph", "paragraph": {"rich_text": [...]}}`. A block
  /// whose payload is missing yields an empty map, so the converter can read
  /// a field without checking whether the block is whole.
  Map<String, dynamic> get payload {
    final value = raw[type];
    if (value is Map<String, dynamic>) return value;
    return const {};
  }

  /// The rich text of this block, if it has any.
  ///
  /// The list Notion writes for every text-bearing block type.
  List<Object?> get richText {
    final value = payload['rich_text'];
    if (value is List) return value;
    return const [];
  }
}
