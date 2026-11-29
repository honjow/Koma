import { komaSheetOptions, komaToastOptions } from '../theme/KomaPopupOptions'
import { webview } from '@kit.ArkWeb'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { hasNewSourceClearance, sourceChallengeWebUserAgent, sourceClearanceCookieState } from '../sourceRuntime/SourceWebChallengeGate'
import { cancelSourceWebDocument, cancelSourceWebProbe, probeSourceWebSession,
  stageSourceWebDocument } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { renderedDocumentFallbackEnabled as sourceRenderedDocumentFallbackEnabled,
  renderedDocumentReadySelector } from '../sourceRuntime/SourceWebsitePolicy'
import { MangaWebRouteParam } from '../common/RouterHelper'
import { AppStrings } from '../i18n/AppStrings'
import { mangaHttpUrl } from '../model/MangaWebLink'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { appSourceWebSessionStore, readSourceWebCookies, sourceWebOrigin, SourceWebSessionStatus } from '../sourceRuntime/SourceWebSessionStore'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalScaffold } from './KomaModalScaffold'
import { MangaWebView } from './MangaWebView'
import { KomaActionButton } from './ui/KomaActionButton'
import { readSourceWebAccessToken } from '../sourceRuntime/SourceWebToken'
import { KomaIconButton } from './ui/KomaIconButton'

export function sourceWebSessionSheetOptions(onDisappear: () => void, login: boolean = false): SheetOptions {
  return komaSheetOptions({ detents: [SheetSize.LARGE], enableOutsideInteractive: false,
    enableFloatingDragBar: true, onDisappear,
    scrollSizeMode: login ? ScrollSizeMode.CONTINUOUS : undefined,
    keyboardAvoidMode: login ? SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL : undefined,
  })
}

/** Host begins/cancels the scoped grant and owns sheet dismissal and request retry. */
@ComponentV2
export struct SourceWebSessionSheet {
  @Param params: MangaWebRouteParam = { url: '', title: '' }
  @Param autoRetryOnClearance: boolean = false
  @Param mode: 'challenge' | 'verification' | 'login' | 'account' = 'challenge'
  @Param webTokenStorageKey: string = ''
  @Event canProbeOriginal: () => boolean = (): boolean => false
  @Event onCompleted: (status: SourceWebSessionStatus) => void = () => {}
  @Event onClose: () => void = () => {}
  @Event onWebToken: (sessionId: string, documentUrl: string, token: string, current: () => boolean) => Promise<boolean> =
    async (): Promise<boolean> => false
  @Event onWebTokenCompleted: () => void = () => {}
  @Local private loading: boolean = true
  @Local private controllerReady: boolean = false
  @Local private canBack: boolean = false
  @Local private canForward: boolean = false
  @Local private completing: boolean = false
  @Local private completed: boolean = false
  private clearanceBaseline: string | undefined = undefined
  private autoRetryStarted: boolean = false
  private pageRevision: number = 0
  private pageUrl: string = ''
  private pageFailed: boolean = false
  private pageHttpStatus: number = 0
  private autoDocumentAttempt: number = 0
  private active: boolean = false
  private epoch: number = 0
  private controller: webview.WebviewController = new webview.WebviewController()
  private layout: LayoutSafeAreaState = connectLayoutSafeArea()

  aboutToAppear(): void {
    this.active = true
    this.epoch += 1
  }

  aboutToDisappear(): void {
    this.active = false
    this.epoch += 1
    this.controllerReady = false
    this.clearanceBaseline = undefined
    const session = this.params.sourceSession
    if (!this.completed && session !== undefined) {
      cancelSourceWebProbe(session.sourceId, session.sessionId)
      cancelSourceWebDocument(session.sourceId, session.sessionId)
    }
  }

  @Monitor('params')
  private sessionChanged(): void {
    this.epoch += 1
    this.completing = false
    this.completed = false
    this.clearanceBaseline = undefined
    this.autoRetryStarted = false
    this.pageUrl = ''
    this.pageFailed = false
    this.pageHttpStatus = 0
    const session = this.params.sourceSession
    if (session !== undefined) cancelSourceWebDocument(session.sourceId, session.sessionId)
    if (this.active && this.controllerReady) this.loadInitialPage()
  }

  private close(): void {
    if (!this.active) return
    // Invalidate before notifying: cookie persistence may still be awaiting.
    this.active = false
    this.epoch += 1
    this.clearanceBaseline = undefined
    const session = this.params.sourceSession
    if (session !== undefined) {
      cancelSourceWebProbe(session.sourceId, session.sessionId)
      cancelSourceWebDocument(session.sourceId, session.sessionId)
    }
    this.onClose()
  }

  private isCurrent(epoch: number, sourceId: string, sessionId: string): boolean {
    return this.active && this.epoch === epoch && this.params.sourceSession?.sourceId === sourceId &&
      this.params.sourceSession?.sessionId === sessionId && !this.completed
  }

  private updateNavState(): void {
    if (!this.active || !this.controllerReady) return
    try {
      this.canBack = this.controller.accessBackward()
      this.canForward = this.controller.accessForward()
    } catch (_error) {
      this.canBack = false
      this.canForward = false
    }
  }

  private loadInitialPage(): void {
    if (!this.active) return
    this.controllerReady = true
    // Cloudflare Turnstile runs in a cross-origin iframe; its cookies must be accepted.
    try {
      webview.WebCookieManager.putAcceptCookieEnabled(true)
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true)
    } catch (_error) {}
    const url = mangaHttpUrl(this.params.url)
    if (url === undefined) {
      this.loading = false
      return
    }
    const session = this.params.sourceSession
    const loginUserAgent = session === undefined ? undefined :
      appSourceWebSessionStore.pendingLoginUserAgent(session.sourceId, session.sessionId)
    const policy = session === undefined ? undefined :
      appSourceRuntimeRegistry.lookup(session.sourceId).entry?.websitePolicy
    const useEngineIdentity = policy?.systemWebAgentOrigins?.includes(sourceWebOrigin(url)) === true
    try {
      const nativeUa = this.controller.getUserAgent()
      // Set the identity before every session load, including a controller reused by unified search.
      const userAgent = loginUserAgent ?? sourceChallengeWebUserAgent(nativeUa, useEngineIdentity)
      this.controller.setCustomUserAgent(userAgent)
      DiagnosticLogger.info('source_web_session', 'engine_context',
        'nativeOpenHarmony=' + nativeUa.includes('OpenHarmony') +
        ' nativeAndroid=' + nativeUa.includes('Android') + ' customUaPresent=' + (userAgent.length > 0) +
        ' customUaEqualsNative=' + (userAgent === nativeUa) + ' verificationAndroid=' + userAgent.includes('Android'))
    } catch (_error) {
      this.controllerReady = false
      this.loading = false
      DiagnosticLogger.warn('source_web_session', 'identity_setup_failed', 'stage=set_user_agent')
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_web_session_failed') }))
      return
    }
    if (this.autoRetryOnClearance && this.clearanceBaseline === undefined) {
      try { this.clearanceBaseline = readSourceWebCookies(url) }
      catch (_error) { /* Missing baseline disables automatic retry; manual completion remains. */ }
    }
    this.loading = true
    try { this.controller.loadUrl(url) }
    catch (_error) { this.loading = false }
  }

  private navigate(action: string): void {
    if (!this.active || !this.controllerReady || this.completing || this.completed) return
    try {
      if (action === 'back' && this.controller.accessBackward()) this.controller.backward()
      else if (action === 'forward' && this.controller.accessForward()) this.controller.forward()
      else if (action === 'refresh') this.controller.refresh()
    } catch (_error) { this.updateNavState() }
  }

  private navigationRequested(event: OnLoadInterceptEvent): boolean {
    if (!this.active || !event.data.isMainFrame()) return false
    this.pageRevision += 1
    this.pageUrl = event.data.getRequestUrl()
    this.pageFailed = false
    this.pageHttpStatus = 0
    this.loading = true
    DiagnosticLogger.info('source_web_session', 'navigation_requested', 'revision=' + this.pageRevision)
    this.updateNavState()
    return false
  }

  private pageBegan(event?: OnPageBeginEvent): void {
    if (!this.active) return
    // ArkWeb may report the main HTTP failure before onPageBegin. Only the
    // next main-frame request may reset it, never this later display callback.
    if (this.pageUrl !== (event?.url ?? '')) this.pageRevision += 1
    this.pageUrl = event?.url ?? ''
    this.loading = true
    DiagnosticLogger.info('source_web_session', 'document_begin',
      'revision=' + this.pageRevision + ' sameRequestDocument=' + (this.pageUrl === this.params.url) +
      ' sameRequestOrigin=' + (sourceWebOrigin(this.pageUrl) === sourceWebOrigin(this.params.url)))
    this.updateNavState()
  }

  private pageEnded(event?: OnPageEndEvent): void {
    if (!this.active) return
    this.loading = false
    this.updateNavState()
    // Record gate facts only: URLs, cookie values and session identifiers stay private.
    DiagnosticLogger.info('source_web_session', 'document_end',
      'revision=' + this.pageRevision + ' automatic=' + this.autoRetryOnClearance + ' attempted=' + this.autoRetryStarted +
      ' failed=' + this.pageFailed + ' baselineKnown=' + (this.clearanceBaseline !== undefined) +
      ' matchingDocument=' + (event !== undefined && event.url === this.pageUrl) +
      ' sessionPresent=' + (this.params.sourceSession !== undefined))
    const endedSession = this.params.sourceSession
    if (this.webTokenStorageKey.length === 0 && endedSession !== undefined && event !== undefined &&
      event.url === this.pageUrl && !this.pageFailed) {
      void this.autoCompleteRenderedDocument(this.epoch, endedSession.sourceId, endedSession.sessionId)
    }
    // A document challenge needs a source-declared success marker. The fact
    // that a native GET succeeds at HTTP level cannot complete this sheet.
    if (endedSession?.requiresDocumentReadiness) return
    // A declared readiness selector owns automatic completion; clearance/probe
    // remains the path for sources that only declare the boolean fallback.
    if (renderedDocumentReadySelector(endedSession === undefined ? undefined :
      appSourceRuntimeRegistry.lookup(endedSession.sourceId).entry?.websitePolicy).length > 0) return
    if (!this.autoRetryOnClearance || this.autoRetryStarted ||
      this.clearanceBaseline === undefined || event === undefined || event.url !== this.pageUrl || this.params.sourceSession === undefined) return
    try {
      const currentUrl = this.controller.getUrl()
      const origin = sourceWebOrigin(this.params.url)
      if (origin.length === 0 || currentUrl !== event.url) return
      if (sourceWebOrigin(currentUrl) !== origin) {
        const session = this.params.sourceSession
        if (!this.pageFailed && this.canProbeOriginal() &&
          appSourceWebSessionStore.canProbeRedirectedDocument(session.sourceId, session.sessionId, currentUrl)) {
          this.autoRetryStarted = true
          DiagnosticLogger.info('source_web_session', 'native_probe_candidate', 'action=validate_original_get_after_redirect')
          void this.completeSourceSession(true, true)
          return
        }
        DiagnosticLogger.info('source_web_session', 'automatic_wait', 'reason=document_origin_mismatch')
        return
      }
      const cookies = readSourceWebCookies(this.params.url)
      try {
        const currentCookies = currentUrl === this.params.url ? cookies :
          readSourceWebCookies(currentUrl)
        DiagnosticLogger.info('source_web_session', 'cookie_context',
          'firstPartyAllowed=' + webview.WebCookieManager.isCookieAllowed() +
          ' thirdPartyAllowed=' + webview.WebCookieManager.isThirdPartyCookieAllowed() +
          ' sameRequestUrl=' + (currentUrl === this.params.url) +
          ' requestCookiePresent=' + (cookies.length > 0) + ' currentCookiePresent=' + (currentCookies.length > 0) +
          ' baselineClearance=' + sourceClearanceCookieState(this.clearanceBaseline) +
          ' requestClearance=' + sourceClearanceCookieState(cookies) +
          ' currentClearance=' + sourceClearanceCookieState(currentCookies))
      } catch (_error) {
        DiagnosticLogger.info('source_web_session', 'cookie_context', 'state=unavailable')
      }
      const changedClearance = hasNewSourceClearance(this.clearanceBaseline, cookies)
      // mh160 may solve CF, then redirect its mobile browser to a broken search
      // landing page (CURRENT_STATUS SOURCE_WEB_SESSION,197599–605). The exact
      // original GET recovered with that session while the landing was404.
      // A same-origin404 is only permission to
      // probe once with a present clearance; it can never grant a session itself.
      const failedLanding = this.pageFailed && this.pageHttpStatus === 404 && currentUrl !== this.params.url &&
        this.canProbeOriginal() && sourceClearanceCookieState(cookies) === 'present'
      if (this.pageFailed && !failedLanding) return
      // A claimed native challenge may open an already-working Web session.
      // No Web403 or cookie change is required to test that original read once;
      // the pending native probe, not this document, must establish success.
      const needsNativeProbe = failedLanding || (!changedClearance && this.canProbeOriginal() && currentUrl === this.params.url &&
        sourceClearanceCookieState(this.clearanceBaseline) === 'missing' && sourceClearanceCookieState(cookies) === 'missing')
      if (!changedClearance && !needsNativeProbe) {
        DiagnosticLogger.info('source_web_session', 'automatic_wait',
          'reason=' + (hasNewSourceClearance('', cookies) ? 'unchanged_clearance' : 'no_clearance'))
        return
      }
      this.autoRetryStarted = true
      DiagnosticLogger.info('source_web_session', needsNativeProbe ? 'native_probe_candidate' : 'clearance_candidate',
        needsNativeProbe ? 'action=validate_original_get_once' : 'action=retry_original_once')
      void this.completeSourceSession(true, needsNativeProbe, failedLanding)
    } catch (_error) { /* Keep the visible challenge and manual control. No cookie values in diagnostics. */ }
  }

  private pageVisible(event?: OnPageVisibleEvent): void {
    const session = this.params.sourceSession
    if (!this.active || this.pageFailed || this.webTokenStorageKey.length > 0 || session === undefined ||
      event === undefined || event.url !== this.pageUrl) return
    // Explicit source content readiness may finish before unrelated subresources.
    // The async gate still owns document/epoch/origin checks and main-frame errors.
    void this.autoCompleteRenderedDocument(this.epoch, session.sourceId, session.sessionId, true)
  }

  private consoleMessage(event: OnConsoleEvent): boolean {
    if (!this.active) return false
    // Only a standard challenge error code may enter the log, never arbitrary page output.
    const code = /\[Cloudflare Turnstile\] Error: ([0-9]{6})(?![0-9])/.exec(event.message.getMessage())
    if (code !== null) DiagnosticLogger.info('source_web_session', 'challenge_console', 'code=' + code[1])
    return false
  }

  private resourceFailed(request: WebResourceRequest, kind: string, code: number): void {
    if (!this.active) return
    if (request.isMainFrame() && request.getRequestUrl() === this.pageUrl) {
      this.pageHttpStatus = kind === 'http' ? code : 0
    }
    DiagnosticLogger.info('source_web_session', 'resource_failed',
      'revision=' + this.pageRevision + ' kind=' + kind + ' code=' + code + ' mainFrame=' + request.isMainFrame() +
      ' matchingDocument=' + (request.getRequestUrl() === this.pageUrl))
    this.mainPageFailed(request)
  }

  private mainPageFailed(request: WebResourceRequest): void {
    if (!this.active || !request.isMainFrame() || request.getRequestUrl() !== this.pageUrl) return
    this.pageFailed = true
    this.loading = false
    this.updateNavState()
  }

  private renderedDocumentFallbackEnabled(sourceId: string): boolean {
    return sourceRenderedDocumentFallbackEnabled(appSourceRuntimeRegistry.lookup(sourceId).entry?.websitePolicy)
  }

  private delay(milliseconds: number): Promise<void> {
    return new Promise<void>((resolve: (value: void) => void): void => {
      setTimeout((): void => { resolve() }, milliseconds)
    })
  }

  private async renderedDocumentReady(selector: string, expectedDocument?: string): Promise<boolean> {
    try {
      const raw = await this.controller.runJavaScript(
        "(() => { try { return " + (expectedDocument === undefined ? '' :
          'location.href === ' + JSON.stringify(expectedDocument) + ' && ') +
        "(document.readyState === 'interactive' || document.readyState === 'complete') && document.querySelector(" +
        JSON.stringify(selector) + ") !== null } catch (e) { return false } })()")
      if (typeof raw !== 'string' || raw.length === 0 || raw.length > 16) return false
      if (raw === 'true' || raw === '"true"') return true
      return JSON.parse(raw) === true
    } catch (_error) {
      return false
    }
  }

  /** Close the verification sheet only after the declared content actually exists. */
  private async autoCompleteRenderedDocument(epoch: number, sourceId: string, sessionId: string,
    documentVisible: boolean = false): Promise<void> {
    // A site being reachable after its challenge does not complete its login.
    if (this.mode !== 'challenge') return
    const policy = appSourceRuntimeRegistry.lookup(sourceId).entry?.websitePolicy
    const verification = this.params.sourceSession?.requiresDocumentReadiness === true
    const fallbackSelector = renderedDocumentReadySelector(policy)
    // R5 showed a real, ready homepage but unchanged clearance kept a POST's
    // verifier open. An explicit success marker can finish only its Web grant;
    // it neither authorizes HTML handoff nor completes an account login.
    const authorizationOnly = !verification && fallbackSelector.length === 0 && this.autoRetryOnClearance &&
      this.webTokenStorageKey.length === 0
    const selector = verification ? (policy?.webSessionReadySelector ?? '') :
      fallbackSelector.length > 0 ? fallbackSelector : authorizationOnly ? (policy?.webSessionReadySelector ?? '') : ''
    if (selector.length === 0 || this.autoRetryStarted || (this.loading && !documentVisible) || this.pageFailed || this.completing ||
      this.completed) return
    const documentUrl = this.pageUrl
    const revision = this.pageRevision
    const initialOrigin = sourceWebOrigin(this.params.url)
    if ((verification || authorizationOnly) && (initialOrigin.length === 0 || sourceWebOrigin(documentUrl) !== initialOrigin)) return
    const authorizationCurrent: (() => boolean) | undefined = authorizationOnly ? (): boolean => {
      try {
        return this.isCurrent(epoch, sourceId, sessionId) && this.controllerReady && !this.pageFailed &&
          this.pageRevision === revision && this.pageUrl === documentUrl && this.controller.getUrl() === documentUrl &&
          sourceWebOrigin(this.params.url) === initialOrigin && sourceWebOrigin(documentUrl) === initialOrigin
      } catch (_error) { return false }
    } : undefined
    const attempt = this.autoDocumentAttempt + 1
    this.autoDocumentAttempt = attempt
    const current = (): boolean => this.isCurrent(epoch, sourceId, sessionId) && !this.autoRetryStarted &&
      (!this.loading || documentVisible) && !this.pageFailed && !this.completing && this.autoDocumentAttempt === attempt &&
      this.pageRevision === revision && this.pageUrl === documentUrl &&
      (authorizationCurrent === undefined || authorizationCurrent())
    for (let index = 0; index < 40; index += 1) {
      if (!current()) return
      const ready = await this.renderedDocumentReady(selector, authorizationOnly ? documentUrl : undefined)
      if (!current()) return
      if (ready) {
        if (documentVisible) {
          this.loading = false
          this.updateNavState()
        }
        this.autoRetryStarted = true
        // Verification can redirect to same-origin results. Retry the original
        // request with the verified session instead of staging that HTML.
        if (authorizationCurrent === undefined) await this.completeSourceSession(true, false, false, !verification)
        else await this.completeSourceSession(true, false, false, false, authorizationCurrent)
        return
      }
      await this.delay(500)
    }
  }

  /** Capture only the visible requested document; no source JS, cookies or other tabs. */
  private async stageRenderedDocument(epoch: number, sourceId: string, sessionId: string): Promise<boolean> {
    const session = this.params.sourceSession
    const requestHandle = session?.requestHandle
    const policyEnabled = this.renderedDocumentFallbackEnabled(sourceId)
    if (requestHandle === undefined || !policyEnabled || this.pageFailed || this.loading) {
      DiagnosticLogger.info('source_web_session', 'document_capture_blocked',
        'reason=' + (requestHandle === undefined ? 'no_request_handle' : !policyEnabled ? 'policy_disabled' :
          this.pageFailed ? 'page_failed' : 'loading') + ' revision=' + this.pageRevision)
      return false
    }
    try {
      const raw = await this.controller.runJavaScript(
        "(() => { try { return JSON.stringify({url: location.href, type: document.contentType || '', ready: document.readyState, html: document.documentElement ? document.documentElement.outerHTML : ''}) } catch (e) { return '' } })()")
      if (!this.isCurrent(epoch, sourceId, sessionId) || typeof raw !== 'string' ||
        raw.length === 0 || raw.length > 4 * 1024 * 1024) {
        DiagnosticLogger.info('source_web_session', 'document_capture_blocked',
          'reason=result_invalid current=' + this.isCurrent(epoch, sourceId, sessionId) +
          ' string=' + (typeof raw === 'string') + ' length=' + (typeof raw === 'string' ? raw.length : -1))
        return false
      }
      // ArkWeb returns the script value as JSON. A script that already returns
      // a JSON string is encoded once more, so decode until a plain object is
      // reached instead of silently reading an empty document.
      let decoded: Object = JSON.parse(raw) as Object
      let nested = false
      if (typeof decoded === 'string') {
        decoded = JSON.parse(decoded as string) as Object
        nested = true
      }
      if (decoded === null || typeof decoded !== 'object' || Array.isArray(decoded)) {
        DiagnosticLogger.info('source_web_session', 'document_capture_blocked',
          'reason=decoded_invalid nested=' + nested + ' rawLength=' + raw.length)
        return false
      }
      const parsed = decoded as Record<string, Object>
      const url = typeof parsed['url'] === 'string' ? parsed['url'] as string : ''
      const type = typeof parsed['type'] === 'string' ? (parsed['type'] as string).toLowerCase() : ''
      const ready = parsed['ready'] === 'complete' || parsed['ready'] === 'interactive'
      const html = typeof parsed['html'] === 'string' ? parsed['html'] as string : ''
      if (!ready || html.length === 0 || html.length > 2 * 1024 * 1024) {
        DiagnosticLogger.info('source_web_session', 'document_capture_blocked',
          'reason=' + (!ready ? 'not_ready' : 'html_size') + ' bytes=' + html.length +
          ' nested=' + nested + ' rawLength=' + raw.length)
        return false
      }
      if (type.length > 0 && !type.includes('text/html') && !type.includes('application/xhtml+xml')) {
        DiagnosticLogger.info('source_web_session', 'document_capture_blocked', 'reason=content_type')
        return false
      }
      const staged = stageSourceWebDocument(sourceId, sessionId, requestHandle, url, html)
      DiagnosticLogger.info('source_web_session', 'document_handoff',
        'state=' + (staged ? 'staged' : 'rejected') + ' bytes=' + html.length +
        ' sameRequest=' + (url === this.params.url))
      return staged
    } catch (_error) {
      DiagnosticLogger.warn('source_web_session', 'document_capture_failed', 'stage=run_javascript')
      return false
    }
  }

  private async completeSourceSession(automatic: boolean = false, needsNativeProbe: boolean = false,
    failedLanding: boolean = false, documentReady: boolean = false, authorizationCurrent?: () => boolean): Promise<void> {
    DiagnosticLogger.info('source_web_session', 'complete_enter',
      'automatic=' + automatic + ' loading=' + this.loading + ' completing=' + this.completing +
      ' completed=' + this.completed + ' controllerReady=' + this.controllerReady +
      ' failed=' + this.pageFailed + ' revision=' + this.pageRevision +
      ' sessionPresent=' + (this.params.sourceSession !== undefined))
    if (!this.active || !this.controllerReady || this.loading || this.completing || this.completed ||
      this.params.sourceSession === undefined || this.params.sourceSession.sessionId.length === 0) return
    if (authorizationCurrent !== undefined && !authorizationCurrent()) return
    const epoch = this.epoch
    const pageRevision = this.pageRevision
    const sourceId = this.params.sourceSession.sourceId
    const sessionId = this.params.sourceSession.sessionId
    this.completing = true
    try {
      if (this.webTokenStorageKey.length > 0) {
        if (automatic || this.pageFailed) return
        const documentUrl = this.controller.getUrl()
        const current = (): boolean => this.isCurrent(epoch, sourceId, sessionId) && this.controllerReady &&
          !this.loading && !this.pageFailed && this.pageRevision === pageRevision &&
          this.controller.getUrl() === documentUrl
        const loginOrigin = sourceWebOrigin(this.params.url)
        if (sourceWebOrigin(documentUrl) !== loginOrigin) throw new Error('source_web_session_failed')
        const token = await readSourceWebAccessToken(this.controller, loginOrigin, this.webTokenStorageKey, current)
        if (!current()) return
        if (token.length === 0) {
          this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_login_required') }))
          return
        }
        if (!await this.onWebToken(sessionId, documentUrl, token, current)) {
          if (current()) {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_login_failed') }))
          }
          return
        }
        if (!current()) return
        this.completed = true
        this.onWebTokenCompleted()
        return
      }
      try { webview.WebCookieManager.saveCookieSync() }
      catch (_error) { await webview.WebCookieManager.saveCookieAsync() }
      // Neither a close, unmount nor replacement session may complete an old grant.
      if (!this.isCurrent(epoch, sourceId, sessionId) || !this.controllerReady) return
      if (authorizationCurrent !== undefined && !authorizationCurrent()) return
      const canProbeFailedLanding = automatic && needsNativeProbe && failedLanding
      if (automatic && ((this.pageFailed && !canProbeFailedLanding) || this.loading || this.pageRevision !== pageRevision)) return
      const customUa = this.controller.getCustomUserAgent()
      const actualUa = customUa.length > 0 ? customUa : this.controller.getUserAgent()
      const documentUrl = this.controller.getUrl()
      if (automatic && this.params.sourceSession?.requiresDocumentReadiness &&
        sourceWebOrigin(documentUrl) !== sourceWebOrigin(this.params.url)) return
      const redirectedDocument = sourceWebOrigin(documentUrl) !== sourceWebOrigin(this.params.url) && this.canProbeOriginal() &&
        appSourceWebSessionStore.canProbeRedirectedDocument(sourceId, sessionId, documentUrl)
      let documentStaged = false
      if (this.mode === 'challenge' && authorizationCurrent === undefined && !redirectedDocument &&
        this.renderedDocumentFallbackEnabled(sourceId) && (!automatic || documentReady)) {
        const staged = await this.stageRenderedDocument(epoch, sourceId, sessionId)
        documentStaged = staged
        if (!staged && !automatic) {
          if (this.isCurrent(epoch, sourceId, sessionId)) {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_web_session_failed') }))
          }
          return
        }
      }
      if (((automatic && needsNativeProbe) || redirectedDocument) && !documentStaged) {
        if (!this.canProbeOriginal()) return
        const current = (): boolean => this.isCurrent(epoch, sourceId, sessionId) && this.canProbeOriginal() &&
          !this.loading && this.pageRevision === pageRevision &&
          (!this.pageFailed || (canProbeFailedLanding && this.pageHttpStatus === 404))
        const ready = await probeSourceWebSession(sourceId, sessionId, documentUrl, actualUa, current,
          this.params.sourceSession?.requestHandle)
        if (!ready || !current()) {
          DiagnosticLogger.info('source_web_session', 'automatic_wait', 'reason=native_probe_not_ready')
          if (!automatic && current()) {
            this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_failure_challenge') }))
          }
          return
        }
      }
      // A successful replay proves the original origin. The landing page grants no cross-origin cookies.
      if (authorizationCurrent !== undefined && !authorizationCurrent()) return
      const grantUrl = redirectedDocument ? this.params.url : this.controller.getUrl()
      const status = appSourceWebSessionStore.complete(sourceId, sessionId, grantUrl, actualUa)
      if (status.state !== 'available') throw new Error('session_unavailable')
      try {
        const completedCookies = readSourceWebCookies(grantUrl)
        DiagnosticLogger.info('source_web_session', 'clearance_after_complete',
          'state=' + sourceClearanceCookieState(completedCookies) +
          ' cookiePresent=' + (completedCookies.length > 0))
      } catch (_error) {}
      this.completed = true
      this.onCompleted(status)
    } catch (_error) {
      if (this.isCurrent(epoch, sourceId, sessionId)) {
        this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_web_session_failed') }))
      }
    } finally {
      if (this.active && this.epoch === epoch) this.completing = false
    }
  }

  build() {
    KomaModalScaffold({
      title: this.params.title || AppStrings.get('source_web_open'),
      // The website owns its viewport; only the bottom toolbar has an inset.
      contentHorizontalPadding: 0,
      contentOwnsScrolling: true,
      onClose: () => { this.close() },
    }) {
      Column() {
        if (this.mode === 'login') {
          Text(AppStrings.get('source_web_login_hint'))
            .width('100%')
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
              top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
        }
        Stack({ alignContent: Alignment.Center }) {
          MangaWebView({
            controller: this.controller,
            onControllerAttached: () => { this.loadInitialPage() },
            onLoadIntercept: (event: OnLoadInterceptEvent): boolean => { return this.navigationRequested(event) },
            onPageBegin: (event?: OnPageBeginEvent) => { this.pageBegan(event) },
            onPageVisible: (event?: OnPageVisibleEvent) => { this.pageVisible(event) },
            onPageEnd: (event?: OnPageEndEvent) => { this.pageEnded(event) },
            onConsole: (event: OnConsoleEvent): boolean => { return this.consoleMessage(event) },
            onErrorReceive: (event: OnErrorReceiveEvent) => {
              this.resourceFailed(event.request, 'transport', event.error.getErrorCode())
            },
            onHttpErrorReceive: (event: OnHttpErrorReceiveEvent) => {
              this.resourceFailed(event.request, 'http', event.response.getResponseCode())
            },
          })
          if (this.loading) {
            LoadingProgress()
              .width(ThemeConstants.LOADING_SIZE_LARGE)
              .height(ThemeConstants.LOADING_SIZE_LARGE)
              .color(ThemeConstants.BRAND_PRIMARY)
          }
        }
        .width('100%')
        .layoutWeight(1)
        // User rejected the two-row button stack: navigation and completion share
        // one compact toolbar. Keep verification, dismissal and retry ownership above.
        Row({ space: ThemeConstants.SPACE_SM }) {
          KomaIconButton({
            icon: $r('sys.symbol.chevron_left'), controlSize: ThemeConstants.BUTTON_HEIGHT,
            isEnabled: this.canBack && !this.completing && !this.completed,
            action: () => { this.navigate('back') },
          })
          .accessibilityText(AppStrings.get('web_nav_back'))
          KomaIconButton({
            icon: $r('sys.symbol.chevron_right'), controlSize: ThemeConstants.BUTTON_HEIGHT,
            isEnabled: this.canForward && !this.completing && !this.completed,
            action: () => { this.navigate('forward') },
          })
          .accessibilityText(AppStrings.get('web_nav_forward'))
          KomaIconButton({
            icon: $r('sys.symbol.arrow_clockwise'), controlSize: ThemeConstants.BUTTON_HEIGHT,
            isEnabled: this.controllerReady && !this.completing && !this.completed,
            action: () => { this.navigate('refresh') },
          })
          .accessibilityText(AppStrings.get('web_nav_refresh'))
          Blank()
            .layoutWeight(1)
          KomaActionButton({
            label: AppStrings.get(this.mode === 'account' ? 'source_web_account_complete' : 'source_web_complete'),
            icon: $r('sys.symbol.checkmark'),
            kind: 'primary', compact: true, busy: this.completing,
            isEnabled: this.controllerReady && !this.loading && !this.completed && this.params.sourceSession !== undefined,
            action: () => {
              DiagnosticLogger.info('source_web_session', 'complete_pressed',
                'loading=' + this.loading + ' completing=' + this.completing + ' completed=' + this.completed +
                ' controllerReady=' + this.controllerReady + ' sessionPresent=' + (this.params.sourceSession !== undefined))
              void this.completeSourceSession()
            },
          })
        }
        .width('100%')
        .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
          top: ThemeConstants.SPACE_SM, bottom: this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD })
      }
      .width('100%')
      .height('100%')
    }
  }
}
