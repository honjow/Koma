import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { privateLibraryDiagnostic, privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { AppStrings } from '../i18n/AppStrings'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaEmptyState } from './ui/KomaEmptyState'

export interface PrivateLibraryFailure {
  titleKey: string
  message: string
  retry: () => Promise<void>
  nextPage?: boolean
}

// Keep the retry scoped to the failed operation. Re-entering the root would
// discard the selected library, parent scroll position and loaded pages.
@ObservedV2
export class PrivateLibraryStatus {
  @Trace failure: PrivateLibraryFailure | undefined = undefined
  @Trace retrying: boolean = false
  private provider: string

  constructor(provider: string) {
    this.provider = provider
  }

  fail(titleKey: string, retry: () => Promise<void>, error?: Error, detailKey: string = '',
    nextPage: boolean = false): void {
    const message = error === undefined ? AppStrings.get(detailKey) : privateLibraryFailureMessage(error, this.provider)
    this.failure = { titleKey, message, retry, nextPage }
    if (error !== undefined) {
      DiagnosticLogger.error('private_library', titleKey,
        `[${this.provider}] step=${titleKey} reason=${privateLibraryDiagnostic(error)}`)
    }
  }

  async retry(): Promise<void> {
    const failed = this.failure
    if (!failed || this.retrying) return
    this.retrying = !failed.nextPage
    this.failure = undefined
    try {
      await failed.retry()
    } finally {
      this.retrying = false
    }
  }

  blocking(): boolean {
    return this.retrying || (this.failure !== undefined && !this.failure.nextPage)
  }
}

@ComponentV2
export struct PrivateLibraryState {
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Param loading: boolean = false
  @Param inline: boolean = false
  @Param title: string = ''
  @Param message: string = ''
  @Param failure?: PrivateLibraryFailure = undefined
  @Event onRetry?: () => void = undefined

  @Builder
  private Content() {
    if (this.loading) {
      LoadingProgress()
        .width(ThemeConstants.LOADING_SIZE_LARGE)
        .height(ThemeConstants.LOADING_SIZE_LARGE)
        .color(ThemeConstants.BRAND_PRIMARY)
    } else {
      KomaEmptyState({
        title: this.failure ? AppStrings.get(this.failure.titleKey) : this.title,
        message: this.failure?.message ?? this.message,
        centered: true,
        actionLabel: AppStrings.get('common_retry'),
        showAction: this.failure !== undefined,
        action: () => {
          if (this.onRetry) this.onRetry()
          else void this.failure?.retry()
        },
      })
    }
  }

  build() {
    if (this.inline) {
      Column() {
        this.Content()
      }
      .width('100%')
      .padding(ThemeConstants.SPACE_MD)
    } else {
      Scroll() {
        this.Content()
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Center)
      .padding({ top: this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT,
        bottom: this.safeArea.bottomAvoidHeight, left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
      .backgroundColor(ThemeConstants.BG_SUB)
    }
  }
}
