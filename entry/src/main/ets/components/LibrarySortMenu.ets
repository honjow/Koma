import { AppStrings } from '../i18n/AppStrings'
import { LibrarySortBy, LibrarySortDirection, librarySortDirection } from '../model/LibraryStore'
import { KomaMenuAction, KomaMenuGroup } from './ui/KomaMenuController'

interface LibrarySortOption {
  key: LibrarySortBy
  labelKey: string
  shortKey?: string
}

const SORT_OPTIONS: LibrarySortOption[] = [
  { key: 'title', labelKey: 'library_sort_title' },
  { key: 'lastRead', labelKey: 'library_sort_last_read', shortKey: 'library_sort_short_last_read' },
  { key: 'lastUpdate', labelKey: 'library_sort_last_update', shortKey: 'library_sort_short_last_update' },
  { key: 'added', labelKey: 'library_sort_added', shortKey: 'library_sort_short_added' },
  { key: 'latestChapter', labelKey: 'library_sort_latest_chapter', shortKey: 'library_sort_short_latest_chapter' },
  { key: 'unreadCount', labelKey: 'library_sort_unread_count', shortKey: 'library_sort_short_unread_count' },
  { key: 'chapterCount', labelKey: 'library_sort_chapter_count', shortKey: 'library_sort_short_chapter_count' },
  { key: 'source', labelKey: 'library_sort_source' },
]

function directionLabel(sortBy: LibrarySortBy, direction: LibrarySortDirection): string {
  const ascending = direction === 'asc'
  if (sortBy === 'title' || sortBy === 'source') {
    return AppStrings.get(ascending ? 'library_sort_forward' : 'library_sort_reverse')
  }
  if (sortBy === 'unreadCount' || sortBy === 'chapterCount') {
    return AppStrings.get(ascending ? 'library_sort_fewest_first' : 'library_sort_most_first')
  }
  return AppStrings.get(ascending ? 'library_sort_oldest_first' : 'library_sort_newest_first')
}

export function librarySortLabel(sortBy: LibrarySortBy, compact: boolean = false): string {
  const option = SORT_OPTIONS.find((item: LibrarySortOption): boolean => item.key === sortBy)
  // The shelf's discovery time and the source's publication time must
  // stay distinguishable even on the short rail. Menus use full names.
  if (compact && option?.shortKey) return AppStrings.get(option.shortKey)
  return AppStrings.get(option?.labelKey ?? 'library_sort_last_read')
}

export function librarySortSummary(sortBy: LibrarySortBy, direction?: LibrarySortDirection): string {
  return librarySortLabel(sortBy) + ' · ' + directionLabel(sortBy, librarySortDirection(sortBy, direction))
}

export function librarySortGroups(sortBy: LibrarySortBy, direction: LibrarySortDirection,
  select: (sortBy: LibrarySortBy, direction: LibrarySortDirection) => void, followDefault?: () => void,
  followsDefault: boolean = false): KomaMenuGroup[] {
  const typeItems = SORT_OPTIONS.map((item: LibrarySortOption): KomaMenuAction => ({
    label: AppStrings.get(item.labelKey), selected: !followsDefault && sortBy === item.key,
    action: () => {
      if (sortBy !== item.key) select(item.key, librarySortDirection(item.key))
      else if (followsDefault) select(item.key, direction)
    },
  }))
  if (followDefault !== undefined) {
    typeItems.push({ label: AppStrings.get('library_category_sort_follow_default'), selected: followsDefault,
      action: followDefault })
  }
  const normal = librarySortDirection(sortBy)
  const reverse = normal === 'asc' ? 'desc' : 'asc'
  const directionItems: KomaMenuAction[] = [
    { label: directionLabel(sortBy, normal), selected: direction === normal, action: () => { select(sortBy, normal) } },
    { label: directionLabel(sortBy, reverse), selected: direction === reverse, action: () => { select(sortBy, reverse) } },
  ]
  return [{ id: 'sort-type', items: typeItems }, { id: 'sort-direction', items: directionItems }]
}

// All shelf sorting entries share the native group separator and checkmarks.
@Builder
export function LibrarySortMenuItems(
  sortBy: LibrarySortBy,
  direction: LibrarySortDirection,
  select: (sortBy: LibrarySortBy, direction: LibrarySortDirection) => void,
  followDefault?: () => void,
  followsDefault: boolean = false,
) {
  MenuItemGroup() {
    ForEach(SORT_OPTIONS, (option: LibrarySortOption) => {
      MenuItem({ content: AppStrings.get(option.labelKey) })
        .selected(!followsDefault && sortBy === option.key)
        .selectIcon(true)
        .onClick(() => {
          if (sortBy !== option.key) select(option.key, librarySortDirection(option.key))
          else if (followsDefault) select(option.key, direction)
        })
    }, (option: LibrarySortOption): string => option.key)
    if (followDefault !== undefined) {
      MenuItem({ content: AppStrings.get('library_category_sort_follow_default') })
        .selected(followsDefault)
        .selectIcon(true)
        .onClick(() => { followDefault?.() })
    }
  }
  MenuItemGroup() {
    MenuItem({ content: directionLabel(sortBy, librarySortDirection(sortBy)) })
      .selected(direction === librarySortDirection(sortBy))
      .selectIcon(true)
      .onClick(() => { select(sortBy, librarySortDirection(sortBy)) })
    MenuItem({ content: directionLabel(sortBy, librarySortDirection(sortBy) === 'asc' ? 'desc' : 'asc') })
      .selected(direction !== librarySortDirection(sortBy))
      .selectIcon(true)
      .onClick(() => { select(sortBy, librarySortDirection(sortBy) === 'asc' ? 'desc' : 'asc') })
  }
}
