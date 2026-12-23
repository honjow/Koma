import { ANIMATION_SPEED_KEY, AnimationSpeed, isAnimationSpeed,
  MATERIAL_LEVEL_KEY, MaterialLevel, savedMaterialLevel,
  RESUME_MINI_BAR_MODE_KEY, ResumeMiniBarMode, readResumeMiniBarMode,
  APPEARANCE_PREFERENCES_STORE_NAME, DETAIL_TRANSITION_MODE_KEY, DETAIL_ENTRY_MODE_KEY,
  DETAIL_READ_POSITION_KEY, DETAIL_READ_STYLE_KEY, MangaDetailReadStyle,
  DETAIL_READ_OPACITY_KEY, DETAIL_READ_OPACITY_DEFAULT, isDetailReadOpacity, ACCENT_COLOR_KEY, ACCENT_FAVORITES_KEY,
  AUTO_HIDE_BOTTOM_BAR_KEY, BOTTOM_BAR_DISPLAY_MODE_KEY, DOUBLE_BACK_TO_EXIT_KEY } from './AppearancePreferenceValues'
import {
  DEFAULT_DETAIL_TRANSITION_MODE,
  appearanceAccentValue,
  normalizeAppearanceDetailTransitionMode,
  normalizeAppearanceDetailEntryMode,
  MangaDetailEntryMode,
  connectAppearanceState,
  DEFAULT_APPEARANCE_COLOR_FAVORITES,
  isCustomAppearanceAccentColor,
  MAX_APPEARANCE_COLOR_FAVORITES,
} from '../state/AppearanceState'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { DEFAULT_DETAIL_READ_POSITION, MangaDetailReadPosition, mangaDetailReadPlacement, normalizeMangaDetailReadPosition } from './MangaDetailReadPosition'
import { BottomBarDisplayMode, isBottomBarDisplayMode, resolveBottomBarDisplayMode } from './BottomBarDisplayMode'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { AppStrings } from '../i18n/AppStrings'

export interface AppearancePreferences {
  accentColor: string
}

export const DEFAULT_APPEARANCE_PREFERENCES: AppearancePreferences = {
  accentColor: 'emerald',
}

export const APPEARANCE_ACCENT_PRESETS: string[] = ['emerald', 'ocean', 'rose', 'amber', 'mono']

export function normalizeAppearanceAccentColor(value: string): string {
  if (typeof value !== 'string') return DEFAULT_APPEARANCE_PREFERENCES.accentColor
  const color = value.trim()
  if (APPEARANCE_ACCENT_PRESETS.includes(color)) return color
  if (isCustomAppearanceAccentColor(color)) return color.toUpperCase()
  return DEFAULT_APPEARANCE_PREFERENCES.accentColor
}

export function getAppearanceAccentColorLabel(value: string): string {
  if (isCustomAppearanceAccentColor(value)) {
    return AppStrings.get('appearance_accent_custom')
  }
  if (value === 'ocean') {
    return AppStrings.get('appearance_accent_ocean')
  }
  if (value === 'rose') {
    return AppStrings.get('appearance_accent_rose')
  }
  if (value === 'amber') {
    return AppStrings.get('appearance_accent_amber')
  }
  if (value === 'mono') {
    return AppStrings.get('appearance_accent_mono')
  }
  return AppStrings.get('appearance_accent_emerald')
}

export function getAppearanceAccentColorValue(value: string): ResourceColor {
  return appearanceAccentValue(value, $r('app.color.koma_accent'))
}

const appearanceOperations: Map<string, Promise<void>> = new Map()

export class AppearancePreferencesStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const result = (appearanceOperations.get(key) ?? Promise.resolve()).then(operation)
    appearanceOperations.set(key, result.then(() => {}, () => {}))
    return result
  }

  async load(): Promise<AppearancePreferences> {
    return this.ordered(async (): Promise<AppearancePreferences> => {
      const store = await this.preferences()
      const raw = await store.get(ACCENT_COLOR_KEY, DEFAULT_APPEARANCE_PREFERENCES.accentColor) as string
      const accentColor = normalizeAppearanceAccentColor(raw)
      const state = connectAppearanceState()
      state.accentColor = accentColor
      const speed = await store.get(ANIMATION_SPEED_KEY, AnimationSpeed.BALANCED)
      state.animationSpeed = isAnimationSpeed(speed) ? speed as AnimationSpeed : AnimationSpeed.BALANCED
      state.materialLevelOverride = savedMaterialLevel(await store.get(MATERIAL_LEVEL_KEY, ''))
      state.detailTransitionMode = normalizeAppearanceDetailTransitionMode(
        await store.get(DETAIL_TRANSITION_MODE_KEY, DEFAULT_DETAIL_TRANSITION_MODE) as string)
      state.detailEntryMode = normalizeAppearanceDetailEntryMode(
        await store.get(DETAIL_ENTRY_MODE_KEY, MangaDetailEntryMode.AUTO) as string)
      const readStyle = await store.get(DETAIL_READ_STYLE_KEY, MangaDetailReadStyle.TINTED)
      state.detailReadStyle = readStyle === MangaDetailReadStyle.THEMED ? MangaDetailReadStyle.THEMED : MangaDetailReadStyle.TINTED
      const opacity = await store.get(DETAIL_READ_OPACITY_KEY, DETAIL_READ_OPACITY_DEFAULT)
      state.detailReadOpacity = isDetailReadOpacity(opacity) ? opacity as number : DETAIL_READ_OPACITY_DEFAULT
      state.detailReadPosition = normalizeMangaDetailReadPosition(
        await store.get(DETAIL_READ_POSITION_KEY, DEFAULT_DETAIL_READ_POSITION))
      mangaDetailReadPlacement.setMode(state.detailReadPosition)
      const bottomBarMode = await store.get(BOTTOM_BAR_DISPLAY_MODE_KEY, '')
      const legacyAutoHide = isBottomBarDisplayMode(bottomBarMode) ? '' : await store.get(AUTO_HIDE_BOTTOM_BAR_KEY, '')
      state.bottomBarDisplayMode = resolveBottomBarDisplayMode(bottomBarMode, legacyAutoHide)
      state.resumeMiniBarMode = await readResumeMiniBarMode(store)
      state.doubleBackToExit = await store.get(DOUBLE_BACK_TO_EXIT_KEY, true) as boolean
      const favorites = await store.get(ACCENT_FAVORITES_KEY, '') as string
      state.accentColorFavorites = this.readAccentFavorites(favorites)
      return { accentColor }
    })
  }

  async saveAccentColor(accentColor: string): Promise<AppearancePreferences> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<AppearancePreferences> => {
      const normalized = normalizeAppearanceAccentColor(accentColor)
      const store = await this.preferences()
      await this.writePreference(store, ACCENT_COLOR_KEY, normalized)
      connectAppearanceState().accentColor = normalized
      return { accentColor: normalized }
    }))
  }

  changeAccentFavorite(color: string, add: boolean): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      if (!isCustomAppearanceAccentColor(color)) return
      const normalized = color.toUpperCase()
      const state = connectAppearanceState()
      const next = state.accentColorFavorites.slice()
      const index = next.indexOf(normalized)
      if (add) {
        if (index >= 0 || next.length >= MAX_APPEARANCE_COLOR_FAVORITES) return
        next.push(normalized)
      } else {
        if (index < 0) return
        next.splice(index, 1)
      }
      await this.writePreference(await this.preferences(), ACCENT_FAVORITES_KEY, JSON.stringify(next))
      state.accentColorFavorites = next
    }))
  }

  private readAccentFavorites(raw: string): string[] {
    if (raw === '') return DEFAULT_APPEARANCE_COLOR_FAVORITES.slice()
    try {
      const decoded = JSON.parse(raw) as Object
      if (Array.isArray(decoded)) {
        const colors: string[] = []
        for (const value of decoded as Object[]) {
          if (typeof value !== 'string' || !isCustomAppearanceAccentColor(value)) continue
          const color = value.toUpperCase()
          if (!colors.includes(color)) colors.push(color)
          if (colors.length === MAX_APPEARANCE_COLOR_FAVORITES) break
        }
        return colors
      }
    } catch (_error) {
      // Use the initial palette for malformed stored values.
    }
    return DEFAULT_APPEARANCE_COLOR_FAVORITES.slice()
  }

  saveMaterialLevel(level: MaterialLevel): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), MATERIAL_LEVEL_KEY, level)
      connectAppearanceState().materialLevelOverride = level
    }))
  }

  saveAnimationSpeed(speed: AnimationSpeed): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), ANIMATION_SPEED_KEY, speed)
      connectAppearanceState().animationSpeed = speed
    }))
  }

  saveDetailTransitionMode(mode: string): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      const normalized = normalizeAppearanceDetailTransitionMode(mode)
      await this.writePreference(await this.preferences(), DETAIL_TRANSITION_MODE_KEY, normalized)
      connectAppearanceState().detailTransitionMode = normalized
    }))
  }

  saveDetailEntryMode(mode: string): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      const normalized = normalizeAppearanceDetailEntryMode(mode)
      await this.writePreference(await this.preferences(), DETAIL_ENTRY_MODE_KEY, normalized)
      connectAppearanceState().detailEntryMode = normalized
    }))
  }

  saveDetailReadStyle(style: MangaDetailReadStyle): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), DETAIL_READ_STYLE_KEY, style)
      connectAppearanceState().detailReadStyle = style
    }))
  }

  saveDetailReadOpacity(percent: number): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      if (!isDetailReadOpacity(percent)) throw new Error('invalid_detail_read_opacity')
      await this.writePreference(await this.preferences(), DETAIL_READ_OPACITY_KEY, percent)
      connectAppearanceState().detailReadOpacity = percent
    }))
  }

  saveDetailReadPosition(position: MangaDetailReadPosition): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), DETAIL_READ_POSITION_KEY, position)
      connectAppearanceState().detailReadPosition = position
      mangaDetailReadPlacement.setMode(position)
    }))
  }

  saveBottomBarDisplayMode(mode: BottomBarDisplayMode): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), BOTTOM_BAR_DISPLAY_MODE_KEY, mode)
      connectAppearanceState().bottomBarDisplayMode = mode
    }))
  }

  saveResumeMiniBarMode(mode: ResumeMiniBarMode): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      await this.writePreference(await this.preferences(), RESUME_MINI_BAR_MODE_KEY, mode)
      connectAppearanceState().resumeMiniBarMode = mode
    }))
  }

  saveDoubleBackToExit(enabled: boolean): Promise<void> {
    return this.saveBooleanPreference(DOUBLE_BACK_TO_EXIT_KEY, enabled, () => {
      connectAppearanceState().doubleBackToExit = enabled
    })
  }

  private saveBooleanPreference(key: string, enabled: boolean, publish: () => void): Promise<void> {
    return BackupRestoreActivity.runWrite(() => this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      await this.writePreference(store, key, enabled)
      publish()
    }))
  }

  /** @throws 读取、写入或回滚失败时向设置页面传播；只有写入成功才发布新状态。 */
  private async writePreference(store: preferences.Preferences, key: string, value: string | number | boolean): Promise<void> {
    const existed = await store.has(key)
    const previous = await store.get(key, value)
    try {
      await store.put(key, value)
      await store.flush()
    } catch (error) {
      if (existed) await store.put(key, previous)
      else await store.delete(key)
      await store.flush()
      throw error as Error
    }
  }

  /** @throws 外观偏好存储打开失败时向读取或保存流程传播。 */
  private async preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, APPEARANCE_PREFERENCES_STORE_NAME)
  }
}

export { APPEARANCE_PREFERENCES_STORE_NAME, DETAIL_TRANSITION_MODE_KEY, DETAIL_ENTRY_MODE_KEY,
  DETAIL_READ_POSITION_KEY, DETAIL_READ_STYLE_KEY, DETAIL_READ_OPACITY_KEY, ACCENT_COLOR_KEY, ACCENT_FAVORITES_KEY,
  AUTO_HIDE_BOTTOM_BAR_KEY, BOTTOM_BAR_DISPLAY_MODE_KEY, DOUBLE_BACK_TO_EXIT_KEY } from './AppearancePreferenceValues'
