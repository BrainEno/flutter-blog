/// Page sizes and row caps, in one place (#295).
///
/// Each value is either a page size the client asks the server or the local
/// database for, or a cap that keeps an on-device store bounded. Ports
/// (repository and store interfaces) and their implementations read the same
/// constant, so a default can never drift between the two sides of an
/// override.
///
/// Server-side caps are mirrored, not decided, here: where a constant says it
/// matches the no-wave API, raising it requires the backend to raise its own
/// limit first.
abstract final class AppLimits {
  // --- Local stores -------------------------------------------------------

  /// The most feed articles the offline cache keeps and returns in one read.
  static const int blogCacheMaxRows = 500;

  /// The reading-history rows a single list read returns, newest first.
  static const int readingHistoryPageSize = 200;

  /// The searches the search page offers again, newest first.
  static const int recentSearches = 8;

  /// The unsent comment drafts kept per account, most recently written first;
  /// an older one is dropped when a new article's draft is saved.
  static const int commentDrafts = 20;

  // --- Server pages -------------------------------------------------------

  /// One page of the notification inbox.
  static const int notificationPageSize = 50;

  /// The largest notification page the API accepts.
  static const int notificationMaxPageSize = 100;

  /// One page of the conversation list.
  static const int conversationPageSize = 50;

  /// One page of messages inside a conversation.
  static const int messagePageSize = 100;

  // --- Media ----------------------------------------------------------------

  /// The largest image `POST /me/media` accepts (no-wave REST limit at the
  /// audited upstream revision). The picker downsamples far below it; a Notion
  /// bundle import checks each image against it before uploading.
  static const int mediaUploadMaxBytes = 8 * 1024 * 1024;

  /// The weakest uplink the media upload budget is sized for: 1 Mbit/s, a
  /// congested or edge-of-coverage mobile connection. Used only to derive and
  /// test `AppDurations.mediaUploadTimeout`.
  static const int slowUplinkBytesPerSecond = 125000;

  /// The longest Notion import plan token accepted from a preview (#308): the
  /// no-wave limit of 512 KiB. A longer value is refused, never truncated.
  static const int notionImportPlanMaxTokenBytes = 512 * 1024;

  /// How many rows one Notion query or block listing asks for.
  ///
  /// The API's own maximum: a list endpoint answers at most 100 rows per
  /// page, and asking for more is not an error - it is silently ignored, so
  /// the app would read a short page and wonder why.
  static const int notionPageSize = 100;

  /// How many blocks one append to a page accepts.
  ///
  /// The same number as [notionPageSize] by coincidence and not by kinship: one
  /// is how many rows a list hands back, this is how many children one write
  /// takes. Kept apart because a caller that chunked by the page size would stop
  /// being correct the day either limit moved, and because a body of 100 blocks
  /// is 1 request at this limit and 1 request at that one by accident - which is
  /// the kind of fact worth being able to point at on its own.
  static const int notionBlockChildrenPerRequest = 100;

  /// How many times one Notion request may be sent.
  ///
  /// The first attempt plus one more, and the second one only after Notion
  /// asked the client to wait. Notion's quota is shared by everyone in the
  /// workspace, so a second try is worth exactly one wait - and no more, or a
  /// busy workspace would be hammered by every reader in it.
  static const int notionMaxAttempts = 2;

  /// The most entries a Notion export ZIP may list, files and folders
  /// together, before the app refuses to read it. Mirrors the no-wave desk's
  /// own reader, so a ZIP the web refuses is refused here too.
  static const int notionZipMaxEntries = 2000;

  /// How deep a ZIP inside a ZIP is opened: Notion splits a large workspace
  /// export into part archives inside one outer archive.
  static const int notionZipMaxDepth = 1;

  /// The longest Markdown file name accepted as an article's identity when
  /// it carries no Notion page ID (the desk's limit).
  static const int notionMarkdownMaxFileName = 120;

  /// The longest code block the site keeps; longer ones are cut by the
  /// server, and the conversion says so first.
  static const int notionMarkdownMaxCodeChars = 50000;

  /// How much text Notion takes in one rich text object, counted in UTF-16
  /// units - the unit Notion counts, and the one Dart's `String.length`
  /// already reports, so an emoji costs 2 on both sides.
  ///
  /// A server-enforced length limit: write more and the API rejects the page
  /// rather than clipping it, so the client splits the text across items
  /// instead of shortening an author's words. The split is lossless - a rich
  /// text array is the text, in order - which is why this is a shape limit
  /// rather than a cap the app sets on itself.
  static const int notionRichTextMaxUnits = 2000;

  /// The most an author may choose at once for a Notion import, files
  /// together. Larger than one import request (8 MiB of JSON) because an
  /// export's images travel separately, one media upload each; the Markdown
  /// and CSV inside stay bounded by the request limit.
  static const int notionImportMaxSourceBytes = 64 * 1024 * 1024;

  /// The most images from an export one preview uploads. Each is a separate
  /// media upload sized for a slow uplink, so a larger selection is split by
  /// the author rather than left uploading for an hour.
  static const int notionImportMaxImages = 60;

  /// The largest backup file the Local library will read. A size is checked
  /// before the file is put into memory, because the file comes from another
  /// app (a share sheet, a downloads folder) and a String of a gigabyte is an
  /// out-of-memory kill rather than a message. No library this app exported
  /// gets near it: 32 MiB of Markdown is hundreds of long articles.
  static const int localLibraryImportMaxBytes = 32 * 1024 * 1024;

  /// The most files one Markdown import may take at once.
  ///
  /// A number, not a "no limit", because every row of a batch is written on its
  /// own and listed in a sheet the author is expected to read before agreeing -
  /// and a selection of two thousand files is a folder, which this importer
  /// cannot pick (a directory picker is not available on every platform, and a
  /// recursive read of one needs its own budget). Past the cap the author picks
  /// in rounds; the sheet says which limit it hit rather than truncating.
  static const int markdownImportMaxFiles = 200;

  /// The largest single `.md` file an import reads. A note this long is not a
  /// note, and the size is checked on the file before its bytes are read, so the
  /// author is told "it was not opened" instead of the process being killed.
  static const int markdownImportMaxFileBytes = 2 * 1024 * 1024;

  /// The most bytes an entire selection may put in memory at once.
  ///
  /// Half [localLibraryImportMaxBytes] on purpose: a backup is one file that was
  /// already written whole by this app, while a batch is files from anywhere, and
  /// the total is summed from sizes before any file is read, so exceeding it costs
  /// nothing but a sentence. Files already over [markdownImportMaxFileBytes] are
  /// excluded from that sum: they will not be read, so they are not what this
  /// budget is a budget of.
  static const int markdownImportMaxTotalBytes = 16 * 1024 * 1024;

  /// How far into a chosen file the importer looks when deciding what kind of
  /// file it is. A Word package names its parts at the front of the archive, so
  /// this only bounds how much of a stranger's file is read before the answer is
  /// given - it is not a size cap on anything that is kept.
  static const int localLibrarySniffBytes = 8 * 1024;

  /// The most directory records the app will walk in a container it was handed,
  /// when it walks one only to find out what kind of file it is. Listing records
  /// costs a fraction of a millisecond at this size and the walk stops at the end
  /// of the file either way, so this is not a defence against a large export - it
  /// is the one number that keeps a hostile directory from being walked forever.
  /// A source that reads *content* out of an archive sets its own tolerance
  /// instead: [notionZipMaxEntries] is Notion's, tuned to what a busy workspace
  /// export really contains.
  static const int zipMaxEntries = 2000;

  // --- Display ------------------------------------------------------------

  /// Characters (code points) of body text a list row shows under a title
  /// when the article has no excerpt of its own.
  static const int articleExcerptCharacters = 150;

  /// Lines of excerpt a list row shows before it ends in an ellipsis. The
  /// character cut above decides what is quoted; this decides how much of a
  /// row it may take, whatever the language or however long a summary the
  /// author wrote.
  static const int excerptRowLines = 3;

  /// Lines of excerpt under the lead story, whose title and cover are set
  /// larger and can carry one more line without crowding the list.
  static const int excerptLeadLines = 4;

  /// Headings an article needs before the reader offers a contents list;
  /// with fewer, the list would only repeat what one scroll shows.
  static const int outlineMinHeadings = 3;

  // --- Feed paging --------------------------------------------------------
  //
  // The four list routes the API paginates: the home feed, an author's
  // articles, a category's articles and a tag's articles. They are separate
  // constants because the API defaults them separately, and a reader who
  // compares a category page with a tag page should not see a different
  // number of articles on each without a reason. The API caps `limit` at 100
  // and offers no total, so "a full page" is the only end-of-list signal
  // these routes have.

  /// One page of the home feed.
  static const int blogPageSize = 10;

  /// One page of an author's article list.
  static const int authorPageSize = 20;

  /// One page of a taxonomy's article list - a category's or a tag's.
  ///
  /// The two used to be two numbers that happened to be equal, and the
  /// "there may be more" check read one of them while the other sat in a
  /// different file. Changing one would not have changed the other, so the
  /// page size was really two values that agreed by accident (#428).
  ///
  /// One number, because the endpoint is one endpoint: it caps `limit` at
  /// 100, defaults to 20, and offers the same "a page shorter than the size
  /// asked for is the end of the list" signal for both.
  static const int taxonomyPageSize = 20;

  /// One page of a category's article list.
  static const int categoryPageSize = taxonomyPageSize;

  /// One page of a tag's article list.
  static const int tagPageSize = taxonomyPageSize;

  /// How many categories the catalog asks for in one request.
  static const int categoryListLimit = 100;

  /// How deep the popular order of a feed can be read.
  ///
  /// Mirrors the server's `MAX_ARTICLE_OFFSET_POPULAR`: the order is
  /// re-ranked while it is read, so a deep page can only be refused.
  static const int popularFeedMaxOffset = 10000;

  /// How deep the popular order of an author's list can be read. The bound is
  /// the same server constant as the home feed's popular order
  /// ([popularFeedMaxOffset]); it is spelled out here so the two routes can
  /// be read side by side, and the test below checks that they still agree.
  static const int authorPopularMaxOffset = 10000;

  // --- Search -------------------------------------------------------------

  /// How many results the search endpoint returns at most.
  static const int searchMaxResults = 50;

  /// The longest search query the client sends.
  static const int searchQueryMaxLength = 50;

  // --- Reading ------------------------------------------------------------

  /// How many articles one "related articles" request asks for.
  static const int relatedArticlesLimit = 6;

  /// How many pages of tag lookup the client walks when it resolves the tags
  /// of a list of articles.
  static const int tagLookupPages = 5;

  /// How many editions the API returns for one locale at a time.
  static const int articleEditionsPerLocaleLimit = 50;

  /// The largest article list one request asks for.
  static const int articleListLimit = 100;

  // --- Article content ----------------------------------------------------

  /// The longest text block the client keeps from an article.
  static const int articleBlockMaxTextLength = 20000;

  /// How many list items the Markdown converter keeps from one list.
  static const int markdownListMaxItems = 100;

  /// The longest code-language name the Markdown converter keeps.
  static const int markdownCodeLanguageMaxLength = 50;

  /// no-wave's limit on an article summary, in characters.
  static const int articleSummaryMaxLength = 2000;

  /// How many categories an article may name at once.
  static const int articleMaxCategories = 20;

  /// How many articles the featured shelf holds.
  static const int featuredShelfCapacity = 20;

  // --- Taxonomy -----------------------------------------------------------

  /// The longest taxonomy description the server accepts.
  static const int taxonomyDescriptionMaxLength = 2000;

  /// The longest taxonomy slug the server accepts.
  static const int taxonomySlugMaxLength = 300;

  // --- Authors ------------------------------------------------------------

  /// How many relationships one author's list returns.
  static const int authorRelationshipMaxResults = 100;

  /// How many authors one search returns.
  static const int authorSearchMaxResults = 100;

  /// How deep an author search may page.
  static const int authorSearchMaxOffset = 100000;

  /// The longest author-search query the client sends.
  static const int authorSearchQueryMaxLength = 100;

  // --- Diagnostics --------------------------------------------------------

  /// How many records one diagnostics export carries.
  static const int diagnosticsExportMaxEntries = 100;
}
