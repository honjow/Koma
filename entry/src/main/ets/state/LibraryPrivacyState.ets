import { abilityAccessCtrl, common } from '@kit.AbilityKit'
import { AppStorageV2, window } from '@kit.ArkUI'
import { commonEventManager, systemDateTime } from '@kit.BasicServicesKit'
import { secureRandomBytes } from '../SecureRandom'
import { userAuth } from '@kit.UserAuthenticationKit'
import { AppStrings } from '../i18n/AppStrings'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import type { MangaDetailRouteChromeState } from './MangaDetailRouteChromeState'

const BACKGROUND_GRACE_MS = 30000

// Continuation is keyed by its work ID. A locally privatized book belongs to
// this particular detail destination, even if another copy opens the same ID.
type PrivateWorkOwner = string | MangaDetailRouteChromeState

export enum LibraryPrivacyAuthResult {
  SUCCESS,
  CANCELED,
  UNAVAILABLE,
  FAILED,
}

export function libraryPrivacyAuthMessage(result: LibraryPrivacyAuthResult): string {
  if (result === LibraryPrivacyAuthResult.UNAVAILABLE) return AppStrings.get('library_privacy_auth_unavailable')
  if (result === LibraryPrivacyAuthResult.FAILED) return AppStrings.get('library_privacy_auth_failed')
  return ''
}

function authTypeAvailable(type: userAuth.UserAuthType, level: userAuth.AuthTrustLevel): boolean {
  try {
    userAuth.getAvailableStatus(type, level)
    return true
  } catch (_) {
    return false
  }
}

@ObservedV2
export class LibraryPrivacyState {
  @Trace categoryId: string = ''
  @Trace independentShelfOpen: boolean = false
  @Trace unlocked: boolean = false
  @Trace authenticating: boolean = false
  @Trace presenting: boolean = true
  @Trace foregroundReauthRevision: number = 0
  @Trace workPrivacyRevision: number = 0
  private protectedWorks: Map<PrivateWorkOwner, string> = new Map<PrivateWorkOwner, string>()
  private unlockedWorks: Set<PrivateWorkOwner> = new Set<PrivateWorkOwner>()
  private generation: number = 0
  private backgroundSince: number = -1
  private windowPaused: boolean = false
  private windowStage?: window.WindowStage
  private mainWindow?: window.Window
  private lockSubscription?: commonEventManager.CommonEventSubscriber
  private windowTask: Promise<boolean> = Promise.resolve(true)
  private authInstance?: userAuth.UserAuthInstance
  private readonly onStageEvent = (event: window.WindowStageEventType): void => {
    if (event === window.WindowStageEventType.PAUSED || event === window.WindowStageEventType.HIDDEN) {
      this.windowPaused = true
      this.presenting = false
    } else if (event === window.WindowStageEventType.ACTIVE || event === window.WindowStageEventType.RESUMED) {
      this.windowPaused = false
      this.presenting = this.backgroundSince < 0
    }
  }

  get visibleCategoryId(): string {
    return this.unlocked && this.presenting ? this.categoryId : ''
  }

  get independentShelfVisible(): boolean {
    // Switching a category does not change the authorization of the shelf.
    return this.independentShelfOpen && this.unlocked && this.presenting
  }

  selectIndependentShelfCategory(id: string): boolean {
    if (!this.independentShelfVisible || id.length === 0) return false
    this.categoryId = id
    return true
  }

  async attach(mainWindow: window.Window, stage: window.WindowStage): Promise<void> {
    this.detach()
    this.mainWindow = mainWindow
    this.windowStage = stage
    try {
      stage.on('windowStageEvent', this.onStageEvent)
      const subscriber = await commonEventManager.createSubscriber({
        events: [commonEventManager.Support.COMMON_EVENT_SCREEN_LOCKED, commonEventManager.Support.COMMON_EVENT_SCREEN_OFF]
      })
      await commonEventManager.subscribeToEvent(subscriber, () => { this.lock() })
      if (this.mainWindow === mainWindow) this.lockSubscription = subscriber
      else commonEventManager.unsubscribe(subscriber)
    } catch (_) {
      DiagnosticLogger.warn('library_privacy', 'screen_lock_subscription_failed', '')
    }
  }

  detach(): void {
    if (this.protectedWorks.size > 0) {
      this.protectedWorks.clear()
      this.workPrivacyRevision += 1
    }
    this.leaveCategory()
    try {
      this.windowStage?.off('windowStageEvent', this.onStageEvent)
    } catch (_) {
      // The stage may already have been destroyed.
    }
    this.windowStage = undefined
    this.windowPaused = false
    this.presenting = this.backgroundSince < 0
    this.mainWindow = undefined
    if (this.lockSubscription !== undefined) commonEventManager.unsubscribe(this.lockSubscription)
    this.lockSubscription = undefined
  }

  private protectWindow(enabled: boolean): Promise<boolean> {
    const mainWindow = this.mainWindow
    this.windowTask = this.windowTask.then(async (): Promise<boolean> => {
      if (mainWindow === undefined || this.mainWindow !== mainWindow) return false
      await mainWindow.setWindowPrivacyMode(enabled)
      return true
    }).catch((): boolean => {
      DiagnosticLogger.warn('library_privacy', 'window_privacy_mode_failed', '')
      return false
    })
    return this.windowTask
  }

  onBackground(): void {
    if (this.backgroundSince >= 0) return
    // Redact the previous frame when leaving, before any later foreground redraw.
    // A short background visit can still reuse the local authentication grant.
    this.presenting = false
    this.backgroundSince = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP)
    this.invalidateRequest()
  }

  onForeground(): void {
    const since = this.backgroundSince
    this.backgroundSince = -1
    if (since >= 0 && systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) - since >= BACKGROUND_GRACE_MS) {
      const expiredGrant = this.unlocked
      this.lock()
      // A screen lock or canceled verification may already have ended the grant.
      if (expiredGrant) this.foregroundReauthRevision += 1
    }
    this.presenting = !this.windowPaused
  }

  private invalidateRequest(): void {
    this.generation += 1
    try {
      this.authInstance?.cancel()
    } catch (_) {
      // An authentication result may already be queued. The generation owns it.
    }
  }

  lock(): void {
    this.invalidateRequest()
    this.unlocked = false
    if (this.unlockedWorks.size > 0) {
      this.unlockedWorks.clear()
      this.workPrivacyRevision += 1
    }
  }

  leaveCategory(): void {
    this.lock()
    this.independentShelfOpen = false
    if (this.categoryId.length === 0) return
    this.categoryId = ''
    if (this.protectedWorks.size === 0) void this.protectWindow(false)
  }

  privateContinuation(workId: string): boolean {
    void this.workPrivacyRevision
    return this.protectedWorks.has(workId)
  }

  visibleContinuation(workId: string): boolean {
    void this.workPrivacyRevision
    return this.presenting && this.unlockedWorks.has(workId)
  }

  get hasProtectedWork(): boolean {
    void this.workPrivacyRevision
    return this.protectedWorks.size > 0
  }

  detailWork(owner: MangaDetailRouteChromeState): string | undefined {
    void this.workPrivacyRevision
    return this.protectedWorks.get(owner)
  }

  visibleDetail(owner: MangaDetailRouteChromeState): boolean {
    void this.workPrivacyRevision
    return this.presenting && this.unlockedWorks.has(owner)
  }

  // Only the successful, explicit public -> private save can retain access
  // without a prompt. Keep the shield after expiry, until this route leaves.
  async preserveDetailReading(owner: MangaDetailRouteChromeState, workId: string): Promise<LibraryPrivacyAuthResult> {
    if (!owner.visible || !this.presenting || !workId) return LibraryPrivacyAuthResult.CANCELED
    this.protectedWorks.set(owner, workId)
    this.unlockedWorks.delete(owner)
    const result = await this.protectWork(owner, workId,
      (): boolean => owner.visible && this.presenting && this.detailWork(owner) === workId)
    if (result !== LibraryPrivacyAuthResult.SUCCESS) this.workPrivacyRevision += 1
    return result
  }

  async unlockDetail(context: common.UIAbilityContext, owner: MangaDetailRouteChromeState,
    isCurrent: () => boolean): Promise<LibraryPrivacyAuthResult> {
    const id = this.detailWork(owner)
    if (id === undefined) return LibraryPrivacyAuthResult.CANCELED
    return this.unlockWork(context, owner, id, (): boolean => this.detailWork(owner) === id && isCurrent())
  }

  async activateContinuationPrivacy(
    context: common.UIAbilityContext,
    workId: string,
    isCurrent: () => boolean,
  ): Promise<LibraryPrivacyAuthResult> {
    if (this.visibleContinuation(workId)) return LibraryPrivacyAuthResult.SUCCESS
    return this.unlockWork(context, workId, workId, isCurrent)
  }

  private async unlockWork(context: common.UIAbilityContext, owner: PrivateWorkOwner, workId: string,
    isCurrent: () => boolean): Promise<LibraryPrivacyAuthResult> {
    if (this.backgroundSince >= 0) return LibraryPrivacyAuthResult.CANCELED
    const generation = this.generation
    const result = await this.verify(context)
    if (result !== LibraryPrivacyAuthResult.SUCCESS) return result
    if (!isCurrent() || this.generation !== generation || this.backgroundSince >= 0) return LibraryPrivacyAuthResult.CANCELED
    return this.protectWork(owner, workId, isCurrent)
  }

  private async protectWork(owner: PrivateWorkOwner, workId: string,
    isCurrent: () => boolean): Promise<LibraryPrivacyAuthResult> {
    const generation = this.generation
    const ready = this.lockSubscription !== undefined && await this.protectWindow(true)
    if (!isCurrent() || this.generation !== generation || this.backgroundSince >= 0) {
      if (this.categoryId.length === 0 && this.protectedWorks.size === 0 && ready) void this.protectWindow(false)
      return LibraryPrivacyAuthResult.CANCELED
    }
    if (!ready) return LibraryPrivacyAuthResult.UNAVAILABLE
    this.protectedWorks.set(owner, workId)
    this.unlockedWorks.add(owner)
    this.workPrivacyRevision += 1
    return LibraryPrivacyAuthResult.SUCCESS
  }

  releaseWorkPrivacy(owner: PrivateWorkOwner): void {
    if (!this.protectedWorks.delete(owner)) return
    this.unlockedWorks.delete(owner)
    this.workPrivacyRevision += 1
    if (this.categoryId.length === 0 && this.protectedWorks.size === 0) void this.protectWindow(false)
  }

  releaseContinuationPrivacy(workId: string): void {
    this.releaseWorkPrivacy(workId)
  }

  async openCategory(context: common.UIAbilityContext, id: string, isCurrent: () => boolean,
    independentShelf: boolean = false): Promise<LibraryPrivacyAuthResult> {
    if (this.visibleCategoryId === id && this.independentShelfOpen === independentShelf) return LibraryPrivacyAuthResult.SUCCESS
    const generation = this.generation
    const result = await this.verify(context)
    if (result !== LibraryPrivacyAuthResult.SUCCESS) return result
    if (!isCurrent() || this.generation !== generation || this.backgroundSince >= 0) return LibraryPrivacyAuthResult.CANCELED
    // Enable system snapshot protection before private content can enter the window.
    const ready = this.lockSubscription !== undefined && await this.protectWindow(true)
    if (this.generation !== generation || !isCurrent() || this.backgroundSince >= 0) {
      if (this.categoryId.length === 0 && this.protectedWorks.size === 0 && ready) void this.protectWindow(false)
      return LibraryPrivacyAuthResult.CANCELED
    }
    if (!ready) return LibraryPrivacyAuthResult.UNAVAILABLE
    this.categoryId = id
    // The standalone route owns the grant across its category changes.
    this.independentShelfOpen = independentShelf
    this.unlocked = true
    return LibraryPrivacyAuthResult.SUCCESS
  }

  async verify(context: common.UIAbilityContext): Promise<LibraryPrivacyAuthResult> {
    if (this.authenticating || this.backgroundSince >= 0) return LibraryPrivacyAuthResult.CANCELED
    this.authenticating = true
    const generation = this.generation
    try {
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context,
        ['ohos.permission.ACCESS_BIOMETRIC'])
      if (this.generation !== generation) return LibraryPrivacyAuthResult.CANCELED
      if (permission.authResults[0] !== 0) return LibraryPrivacyAuthResult.UNAVAILABLE
      const strong = userAuth.AuthTrustLevel.ATL3
      const biometricTypes = [userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.FACE]
      const capable = biometricTypes.filter((type: userAuth.UserAuthType): boolean => authTypeAvailable(type, strong))
      const pin = authTypeAvailable(userAuth.UserAuthType.PIN, strong)
      let level = strong
      let separatePin = false
      if (capable.length === 0) {
        level = userAuth.AuthTrustLevel.ATL1
        biometricTypes.forEach((type: userAuth.UserAuthType): void => {
          if (authTypeAvailable(type, level)) capable.push(type)
        })
        separatePin = capable.length > 0 && pin
      }
      if (pin && !separatePin) {
        level = strong
        capable.push(userAuth.UserAuthType.PIN)
      }
      if (capable.length === 0) return LibraryPrivacyAuthResult.UNAVAILABLE
      let code = await this.startAuthentication(capable, level, separatePin)
      if (separatePin && code === userAuth.UserAuthResultCode.CANCELED_FROM_WIDGET && this.generation === generation) {
        code = await this.startAuthentication([userAuth.UserAuthType.PIN], strong, false)
      }
      if (this.generation !== generation || code === userAuth.UserAuthResultCode.CANCELED) return LibraryPrivacyAuthResult.CANCELED
      return code === userAuth.UserAuthResultCode.SUCCESS ? LibraryPrivacyAuthResult.SUCCESS : LibraryPrivacyAuthResult.FAILED
    } catch (_) {
      return LibraryPrivacyAuthResult.UNAVAILABLE
    } finally {
      this.authenticating = false
    }
  }

  /** @throws 系统认证无法启动时向验证流程传播，由其返回不可用。 */
  private startAuthentication(types: userAuth.UserAuthType[], level: userAuth.AuthTrustLevel, separatePin: boolean): Promise<number> {
    const widget: userAuth.WidgetParam = { title: AppStrings.get('library_privacy_auth_title') }
    if (separatePin) widget.navigationButtonText = AppStrings.get('library_privacy_use_device_password')
    const instance = userAuth.getUserAuthInstance({
      challenge: secureRandomBytes(16),
      authType: types,
      authTrustLevel: level,
      skipLockedBiometricAuth: types.includes(userAuth.UserAuthType.PIN),
    }, widget)
    return new Promise<number>((resolve, reject): void => {
      const callback: userAuth.IAuthCallback = {
        onResult: (result: userAuth.UserAuthResult): void => {
          try {
            instance.off('result', callback)
          } catch (_) {
            // A listener cleanup failure must not strand a completed authentication.
            try { DiagnosticLogger.warn('library_privacy', 'auth_listener_cleanup_failed', '') } catch (_logError) {}
          }
          if (this.authInstance === instance) this.authInstance = undefined
          resolve(result.result)
        }
      }
      try {
        instance.on('result', callback)
        this.authInstance = instance
        instance.start()
      } catch (error) {
        this.authInstance = undefined
        try { instance.off('result', callback) } catch (_) {}
        reject(error as Error)
      }
    })
  }
}

export function connectLibraryPrivacyState(): LibraryPrivacyState {
  return AppStorageV2.connect(LibraryPrivacyState, 'v2:libraryPrivacy', () => new LibraryPrivacyState())!
}
