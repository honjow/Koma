import { selectedSourceHomepage } from './SourceHomepageSelection'
import { MangaWebRouteParam, RouterHelper, SourceWebSessionRouteParam } from '../common/RouterHelper'
import { RouteName } from '../common/Constants'
import { appSourceRuntimeRegistry, sourceDisplayName } from './SourceRuntimeAppRegistry'
import { appSourceWebSessionStore } from './SourceWebSessionStore'
import { sourceRejectedRequestRequiresDocumentReadiness, sourceRejectedRequestUrl } from './SourceRuntimeHttpTransport'

/** Prepare an origin-checked session without deciding how the host presents it. */
export function prepareSourceWebSession(sourceId: string, title: string, requestHandle?: string): MangaWebRouteParam | undefined {
  try {
    const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
    // Mirror sources use the same effective homepage for a manual connection
    // and ordinary Web navigation. Missing/invalid preferences must not borrow
    // an older mirror's rejection or the first declared origin. Automatic
    // verification remains bound to its exact operation, even with no unique GET.
    // Registry already normalized the installed homepage at import/reload.
    const mirrorDefault = entry?.websitePolicy?.homepageChoices === undefined
      ? undefined : entry.packageHomepage
    const exactRequestUrl = requestHandle === undefined
      ? (selectedSourceHomepage(sourceId) ?? mirrorDefault) : sourceRejectedRequestUrl(sourceId, requestHandle)
    const url = appSourceWebSessionStore.launchUrl(appSourceRuntimeRegistry, sourceId, exactRequestUrl)
    // Verification uses the same localized source identity as Browse, Search and the source manager.
    const displayName = sourceDisplayName(sourceId, title)
    const status = appSourceWebSessionStore.begin(appSourceRuntimeRegistry, sourceId, url)
    if (status.state !== 'pending') return undefined
    const sourceSession: SourceWebSessionRouteParam = { sourceId, sessionId: status.sessionId }
    if (requestHandle !== undefined) {
      sourceSession.requestHandle = requestHandle
      sourceSession.requiresDocumentReadiness = sourceRejectedRequestRequiresDocumentReadiness(sourceId, requestHandle)
    }
    return { url, title: displayName, sourceSession }
  } catch (_error) {
    return undefined
  }
}

/** Host-owned action: a source cannot open Web or grant itself access to the cookie jar. */
export function openSourceWebSession(sourceId: string, title: string, onCompleted: () => void): boolean {
  const stack = RouterHelper.getAppPathStack()
  if (stack === undefined) return false
  const names = stack.getAllPathName()
  if (names[names.length - 1] === RouteName.SOURCE_WEB_VERIFICATION) return true
  const params = prepareSourceWebSession(sourceId, title)
  if (params === undefined) return false
  params.onSessionCompleted = onCompleted
  try {
    stack.pushPath({ name: RouteName.SOURCE_WEB_VERIFICATION, param: params }, false)
    return true
  } catch (_error) {
    const session = params.sourceSession
    if (session !== undefined) appSourceWebSessionStore.cancel(session.sourceId, session.sessionId)
    return false
  }
}
