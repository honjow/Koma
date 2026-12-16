import { ThemeConstants } from '../theme/ThemeConstants'

export type PrivateLibraryKey = 'komga' | 'kavita' | 'suwayomi' | 'webdav' | 'opds'

export interface PrivateLibraryIcon {
  resource: Resource
  color: ResourceColor
  inset: number
}

// Browse and Settings share the same marks. Only the two white protocol glyphs
// need an inset and a colored tile, the three application logos stand alone.
export const PRIVATE_LIBRARY_ICONS: Record<PrivateLibraryKey, PrivateLibraryIcon> = {
  'komga': { resource: $r('app.media.private_komga'), color: ThemeConstants.SOURCE_KOMGA_COLOR, inset: 0 },
  'kavita': { resource: $r('app.media.private_kavita'), color: ThemeConstants.SOURCE_KAVITA_COLOR, inset: 0 },
  'suwayomi': { resource: $r('app.media.private_suwayomi'), color: ThemeConstants.STATUS_INFO, inset: 0 },
  'webdav': { resource: $r('app.media.private_webdav'), color: ThemeConstants.SOURCE_WEBDAV_COLOR, inset: 5 },
  'opds': { resource: $r('app.media.private_opds'), color: ThemeConstants.SOURCE_OPDS_COLOR, inset: 5 },
}
