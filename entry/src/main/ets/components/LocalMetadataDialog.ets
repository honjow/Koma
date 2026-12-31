import { dismissInputOnDrag, FormInputFocus } from '../state/ScrollInputFocus'
import { CustomContentDialogV2, SymbolGlyphModifier } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import { LocalLibraryMetadataStatus, LocalLibraryStoredMetadata } from '../model/LocalLibraryMetadataService'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaActionButton } from './ui/KomaActionButton'
import { KomaFormTextField } from './ui/KomaFormTextField'
import { KomaDialogActionRow } from './ui/KomaTextInputDialog'

type LocalMetadataStatus = LocalLibraryMetadataStatus | 'unknown'
const LOCAL_METADATA_STATUSES: LocalMetadataStatus[] = ['unknown', 'ongoing', 'completed', 'hiatus', 'cancelled']

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct LocalMetadataDialog {
  @Provider('koma.formInputFocus') private formFocus: FormInputFocus = new FormInputFocus()
  @Require @Param comic: Comic
  @Event cancel: () => void = () => {}
  @Event save: (metadata: LocalLibraryStoredMetadata) => string = () => ''
  @Local private title: string = ''
  @Local private authors: string = ''
  @Local private status: LocalMetadataStatus = 'unknown'
  @Local private coverPath: string = ''
  @Local private error: string = ''

  aboutToAppear(): void {
    const metadata = this.comic.localMetadata
    this.title = metadata?.titleOverride ?? this.comic.title
    this.authors = metadata?.authors?.join(', ') ?? this.comic.author ?? ''
    this.status = metadata?.status ?? 'unknown'
    this.coverPath = metadata?.coverOverridePath ?? ''
  }

  private isFolder(): boolean {
    return this.comic.sourceKind === ComicSourceKind.LOCAL_FOLDER
  }

  private reset(): void {
    this.title = ''
    this.authors = ''
    this.status = 'unknown'
    this.coverPath = ''
    this.error = ''
  }

  private confirm(): void {
    const metadata: LocalLibraryStoredMetadata = {}
    const title = this.title.trim().replace(/\s+/g, ' ')
    if (title.length > 0) metadata.titleOverride = title
    const authors = new Set(this.authors.split(/[,;\u3001]/).map((author: string): string =>
      author.trim().replace(/\s+/g, ' ')).filter((author: string): boolean => author.length > 0))
    if (authors.size > 0) metadata.authors = Array.from(authors)
    if (this.status !== 'unknown') metadata.status = this.status
    const coverPath = this.coverPath.trim()
    if (this.isFolder() && coverPath.length > 0) metadata.coverOverridePath = coverPath
    this.error = this.save(metadata)
  }

  @Builder
  private StatusMenu() {
    Menu() {
      ForEach(LOCAL_METADATA_STATUSES, (status: LocalMetadataStatus) => {
        MenuItem({ content: s('manga_status_' + status),
          symbolEndIcon: this.status === status ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick((): void => { this.status = status })
      }, (status: LocalMetadataStatus): string => status)
    }
  }

  @Builder
  private Form() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      KomaFormTextField({ label: s('manga_detail_local_metadata_field_title'),
        placeholder: s('manga_detail_title_fallback'), value: this.title,
        inputId: 'local-metadata-title',
        change: (value: string): void => { this.title = value } })
      KomaFormTextField({ label: s('manga_detail_local_metadata_field_authors'),
        placeholder: s('manga_detail_creator_unknown'), value: this.authors,
        inputId: 'local-metadata-authors',
        change: (value: string): void => { this.authors = value } })
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(s('manga_detail_local_metadata_field_status'))
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_secondary'))
          .layoutWeight(1)
        KomaActionButton({ componentId: 'local-metadata-status', label: s('manga_status_' + this.status),
          kind: 'secondary', trailingContent: $r('sys.symbol.chevron_down'),
          menuBuilder: (): void => { this.StatusMenu() } })
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.isFolder()) {
        KomaFormTextField({ label: s('manga_detail_local_metadata_field_cover'),
          placeholder: s('manga_detail_local_metadata_cover_placeholder'), value: this.coverPath,
          change: (value: string): void => { this.coverPath = value } })
      }
      if (this.error.length > 0) {
        Text(this.error).width('100%').fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.DANGER)
      }
      KomaActionButton({ label: s('common_reset'), kind: 'ghost', compact: true,
        action: (): void => { this.reset() } })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private DialogContent() {
    Flex({ direction: FlexDirection.Column }) {
      Scroll() {
        this.Form()
      }.width('100%').height('auto').flexShrink(1).edgeEffect(EdgeEffect.None)
        .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), undefined, this.formFocus) })
      KomaDialogActionRow({ confirmLabel: s('common_save'), cancel: this.cancel,
        confirm: (): void => { this.confirm() } }).flexShrink(0)
    }.width('100%').height('auto')
  }

  build() {
    CustomContentDialogV2({ primaryTitle: s('manga_detail_local_metadata_title'),
      contentBuilder: (): void => { this.DialogContent() } })
  }
}
