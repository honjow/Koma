import { HdsNavDestination } from '@kit.UIDesignKit'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { SourceWebSessionSheet, sourceWebSessionSheetOptions } from '../components/SourceWebSessionSheet'
import { appSourceWebSessionStore } from '../sourceRuntime/SourceWebSessionStore'

/** Manual verification presents the same sheet as an in-place source challenge. */
@ComponentV2
export struct SourceWebVerificationDestination {
  @Param params: MangaWebRouteParam = { url: '', title: '' }
  @Event onDismiss: (completed: boolean) => void = () => {}
  @Local private shown: boolean = false
  private completed: boolean = false

  aboutToDisappear(): void {
    const session = this.params.sourceSession
    if (session !== undefined) appSourceWebSessionStore.cancel(session.sourceId, session.sessionId)
  }

  @Builder
  private VerificationSheet() {
    SourceWebSessionSheet({ params: this.params, mode: 'verification',
      onClose: () => { this.shown = false },
      onCompleted: () => {
        this.completed = true
        this.shown = false
      },
    })
  }

  build() {
    HdsNavDestination() {
      Column()
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        .bindSheet($$this.shown, this.VerificationSheet,
          sourceWebSessionSheetOptions(() => { this.onDismiss(this.completed) }))
    }
    .mode(NavDestinationMode.DIALOG)
    .hideTitleBar(true)
    .backgroundColor(Color.Transparent)
    .onShown(() => { this.shown = true })
  }
}
