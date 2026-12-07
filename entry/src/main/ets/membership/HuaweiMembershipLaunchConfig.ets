import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { MEMBERSHIP_DEBUG_BUILD } from './MembershipBuild'
import { MembershipLaunchOffer, parseMembershipLaunchOffer } from './MembershipOffers'

const OFFER_KEY = MEMBERSHIP_DEBUG_BUILD ? 'koma_membership_launch_offer_sandbox' : 'koma_membership_launch_offer'
const FETCH_INTERVAL_SECONDS = 30 * 60

interface RemoteConfigClient {
  readonly productId: string
  readonly appId: string
  readonly clientId: string
  readonly apiKey: string
}

let initialized = false
let pending: Promise<MembershipLaunchOffer | undefined> | undefined

async function fetchLaunchOffer(context: common.Context): Promise<MembershipLaunchOffer | undefined> {
  try {
    // The public build never calls this function, so the AGC SDK is only loaded on the commercial path.
    let client: RemoteConfigClient | undefined
    if (!initialized) {
      const raw = context.resourceManager.getRawFileContentSync('membership/remote-config-client.json')
      const config = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(raw)) as RemoteConfigClient | null
      if (config === null || !config.productId || !config.appId || !config.clientId || !config.apiKey) return undefined
      client = config
    }
    const remoteConfig = (await import('@hw-agconnect/remote-config')).default
    if (client !== undefined) {
      remoteConfig.initialize({
        context,
        regin: 'CN',
        reginBack: 'CN_back',
        agcgwAllRegin: 'connect-drcn.dbankcloud.cn',
        agcgwAllReginBack: 'connect-drcn.hispace.hicloud.com',
        websocketgwAllRegin: 'connect-ws-drcn.hispace.dbankcloud.cn',
        websocketgwAllReginBack: 'connect-ws-drcn.hispace.dbankcloud.com',
        storageUrlRegin: 'https://agc-storage-drcn.platform.dbankcloud.cn',
        storageUrlReginBack: 'https://agc-storage-drcn.cloud.huawei.com.cn',
        agcgwUrl: 'connect-drcn.dbankcloud.cn',
        productId: client.productId,
        appId: client.appId,
        clientId: client.clientId,
        apiKey: client.apiKey,
      })
      initialized = true
    }
    // This is the fetched snapshot, without stale values from the SDK's applied defaults.
    const values = await remoteConfig.fetch(FETCH_INTERVAL_SECONDS)
    const value = values.getValue(OFFER_KEY)
    return typeof value === 'string' ? parseMembershipLaunchOffer(value) : undefined
  } catch (_) {
    return undefined
  }
}

export async function loadHuaweiMembershipLaunchOffer(context: common.Context): Promise<MembershipLaunchOffer | undefined> {
  if (pending !== undefined) return pending
  pending = fetchLaunchOffer(context)
  try {
    return await pending
  } finally {
    pending = undefined
  }
}
