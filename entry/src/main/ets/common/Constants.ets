import { AppStrings } from '../i18n/AppStrings'
import { MEMBERSHIP_ENABLED } from '../membership/MembershipBuild'

export class TabIndex {
  static readonly LIBRARY: number = 0
  static readonly BROWSE: number = 1
  static readonly HISTORY: number = 2
  static readonly SETTINGS: number = 3
}

export class RouteName {
  static readonly MEMBERSHIP_ACCOUNT: string = 'MembershipAccountPage'
  static readonly READER: string = 'ReaderPage'
  static readonly FOOTPRINTS: string = 'FootprintsPage'
  static readonly READING_STATISTICS: string = 'ReadingStatisticsPage'
  static readonly IMPORT: string = 'ImportPage'
  static readonly SEARCH: string = 'SearchPage'
  static readonly MANGA_DETAIL: string = 'MangaDetailPage'
  static readonly CHAPTER_ORDER_WORKBENCH: string = 'ChapterOrderWorkbench'
  static readonly MANGA_MIGRATION: string = 'MangaMigrationPage'
  static readonly MANGA_MIGRATION_SEARCH: string = 'MangaMigrationSearchPage'
  static readonly MANGA_WEB: string = 'MangaWebPage'
  static readonly SOURCE_WEB_VERIFICATION: string = 'SourceWebVerification'
  static readonly SOURCE_BROWSE: string = 'SourceBrowsePage'
  static readonly SOURCE_SEARCH: string = 'SourceSearchPage'
  static readonly SOURCE_RELATED: string = 'SourceRelatedPage'
  static readonly KOMGA_BROWSE: string = 'KomgaBrowsePage'
  static readonly SUWAYOMI_BROWSE: string = 'SuwayomiBrowsePage'
  static readonly SUWAYOMI_SERVER: string = 'SuwayomiServerPage'
  static readonly KAVITA_BROWSE: string = 'KavitaBrowsePage'
  static readonly OPDS_BROWSE: string = 'OpdsBrowsePage'
  static readonly WEBDAV_BROWSE: string = 'WebDavBrowsePage'
  static readonly KOMGA_SERVER: string = 'KomgaServerPage'
  static readonly KAVITA_SERVER: string = 'KavitaServerPage'
  static readonly OPDS_SERVER: string = 'OpdsServerPage'
  static readonly WEBDAV_SERVER: string = 'WebDavServerPage'
  static readonly SOURCE_PACKAGE_MANAGER: string = 'SourcePackageManagerPage'
  static readonly SOURCE_SUBSCRIPTIONS: string = 'SourceSubscriptionsPage'
  static readonly IMAGE_PLUGINS: string = 'ImagePluginsPage'
  static readonly LIBRARY_UPDATES: string = 'LibraryUpdatesPage'
  static readonly SETTINGS_PANE: string = 'SettingsPanePage'
  static readonly LIBRARY_CATEGORIES: string = 'LibraryCategoryManagementPage'
  static readonly PRIVATE_SHELF: string = 'PrivateShelfPage'
  static readonly DOWNLOADS: string = 'DownloadsPage'
  static readonly BACKUP_MANAGEMENT: string = 'BackupManagementPage'
  static readonly DEVICE_SYNC: string = 'DeviceSyncOverviewPage'
  static readonly DEVICE_SYNC_WEBDAV: string = 'DeviceSyncWebDavPage'
  static readonly DEVICE_SYNC_HUAWEI: string = 'DeviceSyncHuaweiCloudPage'
  static readonly DEVICE_SYNC_CONNECTION: string = 'DeviceSyncConnectionPage'
  static readonly DEVICE_SYNC_REVIEW: string = 'DeviceSyncReviewPage'
  static readonly TRACKER_SETTINGS: string = 'TrackerSettingsPage'
  static readonly COLLAPSING_CATEGORIES_LAB: string = 'CollapsingCategoriesLabPage'
}

export const KOMA_BUNDLE_NAME: string = 'com.honjow.koma'
export const KOMA_LAUNCH_ROUTE_PARAM: string = 'koma.launchRoute'
export const KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES: string = 'library_updates'
export const KOMA_LAUNCH_ROUTE_LIBRARY_UPDATE_RESULTS: string = 'library_update_results'
export const KOMA_LAUNCH_ROUTE_DOWNLOADS: string = 'downloads'
export const KOMA_LAUNCH_ROUTE_SOURCE_PACKAGE_MANAGER: string = 'source_package_manager'
export const KOMA_LAUNCH_ROUTE_TRACKER_SETTINGS: string = 'tracker_settings'
export const KOMA_LAUNCH_ROUTE_READER: string = 'reader'

export function tabLabel(index: number): string {
  if (index === TabIndex.LIBRARY) {
    return AppStrings.get('tab_library')
  }
  if (index === TabIndex.BROWSE) {
    return AppStrings.get('tab_browse')
  }
  if (index === TabIndex.HISTORY) {
    return AppStrings.get('tab_history')
  }
  return AppStrings.get(MEMBERSHIP_ENABLED ? 'membership_tab_more' : 'tab_settings')
}
