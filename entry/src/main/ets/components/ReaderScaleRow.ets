import { SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { ReaderPreferences, normalizeReaderPreferences } from '../model/ReaderPreferencesStore'
import { ConciseListRow } from './ui/ConciseListRow'

const SCALE_OPTIONS: string[] = ['reader_scale_fit', 'reader_scale_fill', 'reader_scale_width',
  'reader_scale_height', 'reader_scale_original', 'reader_scale_smart']
const START_OPTIONS: string[] = ['reader_zoom_auto', 'reader_zoom_left', 'reader_zoom_right', 'reader_zoom_center']

@ComponentV2
export struct ReaderScaleRow {
  @Param leadingIcon: Resource | undefined = undefined
  @Require @Param setting: string
  @Require @Param preferences: ReaderPreferences
  @Event onChange: (next: ReaderPreferences) => void = () => {}

  private options(): string[] {
    return this.setting === 'reader_zoom_start' ? START_OPTIONS : SCALE_OPTIONS
  }

  private current(): number {
    return this.setting === 'reader_zoom_start' ? this.preferences.zoomStart : this.preferences.imageScaleType
  }

  private choose(value: number): void {
    if (this.current() === value) return
    const next = normalizeReaderPreferences(this.preferences)
    if (this.setting === 'reader_zoom_start') next.zoomStart = value
    else next.imageScaleType = value
    this.onChange(next)
  }

  @Builder
  private Options(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.options(), (label: string, index: number) => {
        MenuItem({ content: AppStrings.get(label), symbolEndIcon: this.current() === index + 1 ?
          new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.choose(index + 1) }) })
      }, (label: string) => label)
    }
  }

  build() {
    ConciseListRow({ leadingIcon: this.leadingIcon, title: AppStrings.get(this.setting), trailingText: AppStrings.get(this.options()[this.current() - 1]),
      trailingDropdown: true, dropdownMenuEnabled: true,
      dropdownMenuBuilder: (select: (action: () => void) => void) => { this.Options(select) } })
  }
}
