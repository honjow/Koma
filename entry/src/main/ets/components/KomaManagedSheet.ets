import { KomaSheetOptions, komaSheetOptions } from '../theme/KomaPopupOptions'
import { KomaModalNavigation } from './KomaModalNavigation'

type SheetPhase = 'closed' | 'open' | 'closing'

export interface KomaSheetPresentation {
  readonly revision: number
  readonly canOpen: boolean
  readonly isOpen: boolean
  open(): void
  requestClose(): void
}

export interface KomaManagedSheetOptions extends KomaSheetOptions {
  onWillAppear?: undefined
  onWillDisappear?: undefined
  onDisappear?: undefined
}

/** Each presentation has one close request and one completion. */
@ObservedV2
class KomaSheetSession implements KomaSheetPresentation {
  @Trace revision: number = 0
  @Trace private phase: SheetPhase = 'closed'
  @Trace generation: number = 0

  get canOpen(): boolean { return this.phase === 'closed' }
  get isOpen(): boolean { return this.phase === 'open' }

  open(): void {
    if (!this.canOpen) return
    this.generation += 1
    this.phase = 'open'
    this.revision += 1
  }

  requestClose(): void {
    if (this.beginClosing()) this.revision += 1
  }

  beginClosing(): boolean {
    if (!this.isOpen) return false
    this.phase = 'closing'
    return true
  }

  complete(generation: number): boolean {
    if (generation !== this.generation || this.canOpen) return false
    this.phase = 'closed'
    return true
  }
}

export function createKomaSheetPresentation(): KomaSheetPresentation {
  return new KomaSheetSession()
}

/** The host alone owns the binding and the native dismissal callbacks. */
@ComponentV2
export struct KomaManagedSheet {
  @Require @Param presentation: KomaSheetPresentation
  @Param navigation?: KomaModalNavigation = undefined
  @Param keyboardAvoidMode?: SheetKeyboardAvoidMode = undefined
  @Param options?: KomaManagedSheetOptions = undefined
  @Param anchorSize: number | string = '100%'
  @Event canDismiss: () => boolean = () => true
  @Event onBack: () => boolean = () => false
  @Event onClosed: () => void = () => {}
  @BuilderParam content: () => void
  @Local private shown: boolean = false
  private appeared: boolean = false

  private get session(): KomaSheetSession { return this.presentation as KomaSheetSession }

  aboutToAppear(): void { this.applyRequest() }

  @Monitor('presentation.revision')
  private applyRequest(): void {
    this.shown = this.presentation.isOpen
    if (!this.shown && !this.appeared) this.finish(this.session.generation)
  }

  private allowNativeDismissal(reason: DismissReason, generation: number): boolean {
    if (generation !== this.session.generation || !this.presentation.isOpen) return false
    if (reason === DismissReason.PRESS_BACK &&
      (this.onBack() || this.navigation?.consumeNestedBack() === true)) return false
    // This is the native path. Do not change the bindSheet value here.
    return this.canDismiss() && this.session.beginClosing()
  }

  private finish(generation: number): void {
    if (!this.session.complete(generation)) return
    this.appeared = false
    this.onClosed()
  }

  private sheetOptions(): SheetOptions {
    const generation = this.session.generation
    const options = komaSheetOptions(this.options ?? {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      enableOutsideInteractive: false,
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      enableFloatingDragBar: true,
      keyboardAvoidMode: this.keyboardAvoidMode,
    })
    options.onWillAppear = (): void => {
      if (generation === this.session.generation && !this.presentation.canOpen) this.appeared = true
    }
    options.onWillDisappear = (): void => {
      if (generation === this.session.generation) this.session.beginClosing()
    }
    options.onDisappear = (): void => { this.finish(generation) }
    options.onWillDismiss = (action: DismissSheetAction): void => {
      if (this.allowNativeDismissal(action.reason, generation)) action.dismiss()
    }
    // With onWillDismiss registered, ArkUI otherwise rebounds before a
    // successful drag-out. Restore position only when the current sheet vetoes the drag.
    options.onWillSpringBackWhenDismiss = (action: SpringBackAction): void => {
      if (generation === this.session.generation && this.presentation.isOpen && !this.canDismiss()) action.springBack()
    }
    return options
  }

  build() {
    Column() {}
      .width(this.anchorSize)
      .height(this.anchorSize)
      .hitTestBehavior(HitTestMode.None)
      .bindSheet($$this.shown, this.content, this.sheetOptions())
  }
}
