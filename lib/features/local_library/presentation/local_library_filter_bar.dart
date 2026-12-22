import 'package:belog/core/design/design_tokens.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/core/theme/no_wave_typography.dart';
import 'package:belog/features/local_library/presentation/local_library_cubit.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// Filter & sort controls for the device article library.
///
/// Keeps folder chips and sort order in one compact strip above the article
/// list so authors with many local drafts can slice by folder or re-order
/// without leaving the screen. Folder chips render only when the library
/// actually contains at least one folder; the count summary and sort menu stay
/// available whenever there is at least one article or an active filter.
class LocalLibraryFilterBar extends StatelessWidget {
  const LocalLibraryFilterBar({
    super.key,
    required this.folders,
    required this.selectedFolder,
    required this.sortOrder,
    required this.articleCount,
    required this.onSelectFolder,
    required this.onSelectSortOrder,
  });

  final List<String> folders;
  final String? selectedFolder;
  final LocalLibrarySortOrder sortOrder;
  final int articleCount;
  final ValueChanged<String?> onSelectFolder;
  final ValueChanged<LocalLibrarySortOrder> onSelectSortOrder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (folders.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: NoWaveSpacing.small),
                  child: FilterChip(
                    key: const ValueKey('local-folder-chip-all'),
                    label: Text(l10n.localLibraryFolderAll),
                    selected: selectedFolder == null,
                    onSelected: (_) => onSelectFolder(null),
                  ),
                ),
                for (final folder in folders)
                  Padding(
                    padding: const EdgeInsets.only(right: NoWaveSpacing.small),
                    child: FilterChip(
                      key: ValueKey('local-folder-chip-$folder'),
                      label: Text(folder),
                      selected: selectedFolder == folder,
                      onSelected: (_) => onSelectFolder(
                        selectedFolder == folder ? null : folder,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: NoWaveSpacing.small),
        ],
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.localLibraryCountSummary(articleCount),
                key: const ValueKey('local-library-count-summary'),
                style: NoWaveTypography.meta(
                  context,
                ).copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            PopupMenuButton<LocalLibrarySortOrder>(
              key: const ValueKey('local-library-sort-button'),
              tooltip: l10n.localLibrarySortTooltip,
              initialValue: sortOrder,
              onSelected: onSelectSortOrder,
              itemBuilder: (context) => [
                for (final order in LocalLibrarySortOrder.values)
                  PopupMenuItem<LocalLibrarySortOrder>(
                    key: ValueKey('local-library-sort-${order.name}'),
                    value: order,
                    child: Row(
                      children: [
                        if (order == sortOrder)
                          Icon(
                            Icons.check,
                            size: NoWaveIconSize.inline,
                            color: scheme.primary,
                          )
                        else
                          const SizedBox(width: NoWaveIconSize.inline),
                        const SizedBox(width: NoWaveSpacing.small),
                        Text(localLibrarySortOrderLabel(l10n, order)),
                      ],
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: NoWaveSpacing.xs,
                  horizontal: NoWaveSpacing.small,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.sort,
                      size: NoWaveIconSize.inline,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: NoWaveSpacing.xs),
                    Text(
                      localLibrarySortOrderLabel(l10n, sortOrder),
                      style: NoWaveTypography.metaLabel(context),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Localized label for a [LocalLibrarySortOrder].
String localLibrarySortOrderLabel(
  AppLocalizations l10n,
  LocalLibrarySortOrder order,
) => switch (order) {
  LocalLibrarySortOrder.updatedDesc => l10n.localLibrarySortUpdated,
  LocalLibrarySortOrder.createdDesc => l10n.localLibrarySortCreated,
  LocalLibrarySortOrder.titleAsc => l10n.localLibrarySortTitle,
};
