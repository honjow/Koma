import { komaToastOptions, komaDialogMaterial } from '../theme/KomaPopupOptions'
// About layout and update/history behavior ported from NextE. Koma supplies its own identity and routes.
// NextE-only account/debug hooks and license claims are omitted; Koma's packaged third-party notices remain intact.
import { bundleManager, common, Want } from '@kit.AbilityKit'
import { AdvancedDialogV2Button, CustomContentDialogV2, LengthMetrics } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { AppRelease, AppReleaseCacheSnapshot } from '../model/AppRelease'
import { AppReleaseService } from '../model/AppReleaseService'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection } from './ui/GroupedListSection'
import { ReleaseNotesPager } from './ReleaseNotesPager'
import { ThemeConstants } from '../theme/ThemeConstants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// Koma's own community link is user-supplied; do not inherit the reference app's group.
const KOMA_COMMUNITY_GROUP_URL: string = 'https://qm.qq.com/q/BUnks44AV2'

@ComponentV2
export struct KomaAboutContent {
  @Local appVersion: string = ''
  @Local updateChecking: boolean = false;
  @Local updateChecked: boolean = false;
  @Local latestVersion: string = '';
  @Local canUpdate: boolean = false;
  @Local releaseHistory: AppRelease[] = [];
  @Local selectedReleaseIndex: number = 0;
  private updateDialogId: number = -1;
  private releaseSnapshot: AppReleaseCacheSnapshot = new AppReleaseCacheSnapshot();
  private releaseLoadGeneration: number = 0;

  aboutToAppear(): void {
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION)
      .then((info) => {
        this.appVersion = info.versionName
        this.applyReleaseSnapshot(this.releaseSnapshot)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings', 'about_bundle_info_failed', error.message)
      })
    this.loadReleaseHistory()
  }

  private versionText(): string {
    if (this.appVersion.length > 0) {
      return this.appVersion
    }
    return ''
  }

  private updateSubtitle(): string {
    if (this.updateChecked && this.latestVersion.length > 0) {
      if (this.canUpdate) {
        return AppStrings.get('about_update_available').replace('%s', this.latestVersion)
      }
      return AppStrings.get('about_update_latest').replace('%s', this.latestVersion)
    }
    if (this.updateChecking) {
      return AppStrings.get('about_update_checking')
    }
    return AppStrings.get('about_update_hint')
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction()
      .openToast(komaToastOptions({ message: message }))
      .catch((_error: Error) => {})
  }

  private loadReleaseHistory(): void {
    const generation: number = this.releaseLoadGeneration + 1
    this.releaseLoadGeneration = generation
    const context: common.UIAbilityContext = this.ctx()
    AppReleaseService.loadCached(context)
      .then((cached: AppReleaseCacheSnapshot) => {
        if (!this.isCurrentReleaseLoad(generation)) {
          return cached
        }
        this.applyReleaseSnapshot(cached)
        this.updateChecking = true
        return AppReleaseService.refresh(context, cached, false)
      })
      .then((snapshot: AppReleaseCacheSnapshot) => {
        if (this.isCurrentReleaseLoad(generation)) {
          this.applyReleaseSnapshot(snapshot)
        }
      })
      .catch((error: Error) => {
        if (this.isCurrentReleaseLoad(generation)) {
          DiagnosticLogger.warn('settings', 'about_release_refresh_failed', error.message)
        }
      })
      .finally(() => {
        if (this.isCurrentReleaseLoad(generation)) {
          this.updateChecking = false
        }
      })
  }

  private loadReleaseHistoryForDialog(): void {
    const generation: number = this.releaseLoadGeneration + 1
    this.releaseLoadGeneration = generation
    this.updateChecking = true
    const context: common.UIAbilityContext = this.ctx()
    AppReleaseService.loadCached(context)
      .then((cached: AppReleaseCacheSnapshot) => {
        if (cached.releases.length > 0) {
          return cached
        }
        return AppReleaseService.refresh(context, cached, true)
      })
      .then((snapshot: AppReleaseCacheSnapshot) => {
        if (!this.isCurrentReleaseLoad(generation)) {
          return
        }
        this.applyReleaseSnapshot(snapshot)
        if (this.releaseHistory.length === 0) {
          throw new Error('release history unavailable')
        }
        this.showUpdateDialog()
      })
      .catch((error: Error) => {
        if (this.isCurrentReleaseLoad(generation)) {
          DiagnosticLogger.warn('settings', 'about_release_open_failed', error.message)
          this.toast(`${AppStrings.get('about_update_failed')}: ${error.message}`)
        }
      })
      .finally(() => {
        if (this.isCurrentReleaseLoad(generation)) {
          this.updateChecking = false
        }
      })
  }

  private isCurrentReleaseLoad(generation: number): boolean {
    return this.releaseLoadGeneration === generation
  }

  private applyReleaseSnapshot(snapshot: AppReleaseCacheSnapshot): void {
    const copied: AppReleaseCacheSnapshot = snapshot.copy()
    this.releaseSnapshot = copied
    this.releaseHistory = copied.releases
    const latest: AppRelease | null = AppReleaseService.latestStable(copied)
    if (latest === null || latest.version().length === 0) {
      this.latestVersion = ''
      this.canUpdate = false
      this.updateChecked = false
      this.selectedReleaseIndex = 0
      return
    }
    this.latestVersion = latest.version()
    this.canUpdate = AppReleaseService.compareVersions(this.versionText(), this.latestVersion) < 0
    this.updateChecked = true
    this.selectedReleaseIndex = AppReleaseService.indexForVersion(this.releaseHistory, this.versionText())
  }

  private onUpdateRowClick(): void {
    if (this.releaseHistory.length > 0) {
      this.showUpdateDialog()
      return
    }
    this.loadReleaseHistoryForDialog()
  }

  private showUpdateDialog(): void {
    if (this.releaseHistory.length === 0) {
      return
    }
    this.selectedReleaseIndex = AppReleaseService.indexForVersion(this.releaseHistory, this.versionText())
    this.updateDialogId = -1
    this.getUIContext().getPromptAction().openCustomDialog({ systemMaterial: komaDialogMaterial(),
      builder: () => {
        this.UpdateDialog()
      },
      autoCancel: true,
      alignment: DialogAlignment.Center,
    })
      .then((dialogId: number) => {
        this.updateDialogId = dialogId
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('settings', 'about_update_dialog_open_failed', error.message)
        this.toast(AppStrings.get('about_update_failed'))
      })
  }

  private closeUpdateDialog(): void {
    const dialogId: number = this.updateDialogId
    if (dialogId < 0) {
      return
    }
    this.updateDialogId = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(dialogId)
    } catch (_error) {
      // The dialog may already have been dismissed by a system gesture.
    }
  }

  @Builder
  private UpdateDialog() {
    CustomContentDialogV2({
      primaryTitle: this.canUpdate
        ? AppStrings.get('about_update_available').replace('%s', this.latestVersion)
        : AppStrings.get('about_release_notes'),
      contentBuilder: () => {
        this.UpdateDialogContent()
      },
      // The dialog, not the paged body, owns the separation from its fixed action area.
      // Keep the established 24vp horizontal inset and reserve the same bottom inset so
      // a long release-note viewport cannot visually run into the two action buttons
      // when the available height contracts in landscape.
      contentAreaPadding: {
        top: LengthMetrics.vp(0),
        bottom: LengthMetrics.vp(ThemeConstants.SPACE_XL),
        start: LengthMetrics.vp(ThemeConstants.SPACE_XL),
        end: LengthMetrics.vp(ThemeConstants.SPACE_XL),
      },
      buttons: [
        new AdvancedDialogV2Button({
          content: AppStrings.get('common_cancel'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.closeUpdateDialog()
          },
        }),
        new AdvancedDialogV2Button({
          content: AppStrings.get('about_update_open_release'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.closeUpdateDialog()
            this.openReleasePage()
          },
        }),
      ],
    })
  }

  @Builder
  private UpdateDialogContent() {
    ReleaseNotesPager({
      releases: this.releaseHistory,
      initialIndex: this.selectedReleaseIndex,
      emptyText: AppStrings.get('about_update_no_notes'),
      focusRailImage: $r('app.media.release_notes_focus_rail'),
      onReleaseChanged: (index: number) => {
        this.selectedReleaseIndex = index
      },
      onLinkClick: (url: string) => {
        this.openReleaseNoteLink(url)
      },
    })
      .width('100%')
  }

  private openReleaseNoteLink(url: string): void {
    if (url.length === 0) {
      return
    }
    const want: Want = { action: 'ohos.want.action.viewData', uri: url }
    this.ctx().startAbility(want).catch((error: Error) => {
      DiagnosticLogger.warn('settings', 'about_update_open_note_link_failed', error.message)
      this.toast(AppStrings.get('about_update_open_failed'))
    })
  }

  private openReleasePage(): void {
    const release: AppRelease | null = this.selectedRelease()
    if (release === null || release.htmlUrl.length === 0) {
      return
    }
    const want: Want = { action: 'ohos.want.action.viewData', uri: release.htmlUrl }
    this.ctx().startAbility(want).catch((error: Error) => {
      DiagnosticLogger.warn('settings', 'about_update_open_release_failed', error.message)
      this.toast(AppStrings.get('about_update_open_failed'))
    })
  }

  private openCommunityGroup(): void {
    const want: Want = { action: 'ohos.want.action.viewData', uri: KOMA_COMMUNITY_GROUP_URL }
    this.ctx().startAbility(want).catch((error: Error) => {
      DiagnosticLogger.warn('settings', 'about_community_group_open_failed', error.message)
      this.toast(AppStrings.get('about_community_group_open_failed'))
    })
  }

  private selectedRelease(): AppRelease | null {
    if (this.releaseHistory.length === 0) {
      return null
    }
    const index: number = Math.max(0, Math.min(this.releaseHistory.length - 1, this.selectedReleaseIndex))
    return this.releaseHistory[index]
  }

  @Builder
  AppHeader() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text('Koma')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font_primary'))
      Text(AppStrings.get('about_tagline'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_secondary'))
      Text(this.versionText())
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('sys.color.font_secondary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    // Keep the header's vertical spacing when displaying it without a card surface.
    .padding({
      left: ThemeConstants.SPACE_LG,
      right: ThemeConstants.SPACE_LG,
      top: ThemeConstants.SPACE_XL,
      bottom: ThemeConstants.SPACE_LG,
    })
  }

  @Builder
  DividerRow() {
    Divider()
      .strokeWidth(0.5)
      .color($r('sys.color.ohos_id_color_list_separator'))
      .margin({ left: ThemeConstants.SPACE_MD })
  }

  @Builder
  AppInfoRows() {
    Column() {
      ConciseListRow({
        title: AppStrings.get('about_app_name'), leadingIcon: $r('sys.symbol.square_grid_2x2'),
        trailingText: 'Koma',
        showChevron: false,
      })
      this.DividerRow()
      ConciseListRow({
        title: AppStrings.get('about_version'), leadingIcon: $r('sys.symbol.info_circle'),
        trailingText: this.versionText(),
        showChevron: false,
      })
      this.DividerRow()
      ConciseListRow({
        title: AppStrings.get('about_check_update'), leadingIcon: $r('sys.symbol.arrow_clockwise'),
        subtitle: this.updateSubtitle(),
        trailingText: this.updateChecking ? AppStrings.get('about_update_checking') : '',
        showChevron: this.releaseHistory.length > 0 || !this.updateChecking,
        isEnabled: this.releaseHistory.length > 0 || !this.updateChecking,
        action: () => {
          this.onUpdateRowClick()
        },
      })
      this.DividerRow()
      ConciseListRow({
        title: AppStrings.get('about_platform'), leadingIcon: $r('sys.symbol.phone'),
        trailingText: 'HarmonyOS NEXT',
        showChevron: false,
      })
      this.DividerRow()
      ConciseListRow({
        title: AppStrings.get('about_community_group'), leadingIcon: $r('sys.symbol.text_bubble_left_2'),
        subtitle: AppStrings.get('about_community_group_number'),
        action: () => {
          this.openCommunityGroup()
        },
      })
    }
  }

  aboutToDisappear(): void {
    this.releaseLoadGeneration += 1
    this.closeUpdateDialog()
  }

  build() {
    Column({ space: ThemeConstants.SPACE_LG }) {
      this.AppHeader()
      GroupedListSection({ title: AppStrings.get('about_app_info') }) {
        this.AppInfoRows()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
