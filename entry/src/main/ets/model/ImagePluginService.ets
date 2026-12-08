import { taskpool, util } from '@kit.ArkTS'
import { image } from '@kit.ImageKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { systemDateTime } from '@kit.BasicServicesKit'
import { RemoteImageCacheStore } from './RemoteImageCacheStore'
import { imageFileContentHash } from './ImageFileContent'
import { imagePluginNative } from './ImagePluginNative'
import { ImagePluginPlan, ImagePluginConfiguration, ImagePluginContext, imagePluginDefaults, ImagePluginOutput,
  imagePluginStraightAlpha } from './ImageProcessingPlugins'
import { ImageRuleSnapshot, BannerFilterMode, ImageProcessingHint } from './ImageBannerRules'
import { connectImageRuleState } from '../state/ImageRuleState'

interface ProcessedPluginBytes { bytes: ArrayBuffer; extension: string; timedOut?: boolean }

interface ImagePluginExecutionPlan {
  moduleBase64: string
  moduleSha256: string
  configuration: string
  output?: ImagePluginOutput
}

export function imagePluginPlans(snapshot: ImageRuleSnapshot, policy: BannerFilterMode,
  hint?: ImageProcessingHint): ImagePluginPlan[] {
  if (policy === 'off') return []
  const seen: Set<string> = new Set()
  const plans: ImagePluginPlan[] = []
  for (const record of snapshot.records) for (const plugin of record.plugins ?? []) {
    const sourceApplies = hint !== undefined &&
      plugin.application.sourceHints.some((value): boolean => value.kind === hint.kind && value.modes.includes(hint.mode))
    if (!plugin.application.automatic && !sourceApplies) continue
    // Applicability belongs to the plugin, not another user-selected mode.
    // Keep the existing WASM context contract for hint-only processors.
    const context: ImagePluginContext = { application: plugin.application.automatic ? 'auto' : 'source', sourceHint: hint }
    const configuration: ImagePluginConfiguration = { parameters: plugin.parameters,
      settings: imagePluginDefaults(plugin, record.pluginSettings?.[plugin.id]), context }
    const identity = JSON.stringify([plugin.processor.sha256, configuration, plugin.output])
    if (seen.has(identity)) continue
    seen.add(identity)
    plans.push({ plugin, configuration, key: JSON.stringify([record.origin, plugin.id, plugin.id]),
      revision: JSON.stringify([record.origin, plugin.id, plugin.version, record.revision]) })
  }
  return plans
}

/** @throws 图片插件处理或编码失败时向任务调用者传播，由上层回退原图。 */
@Concurrent
async function processImagePlugins(path: string, plans: ImagePluginExecutionPlan[],
  expectedHash: string): Promise<ProcessedPluginBytes> {
  const uptime = (): number => systemDateTime.getUptime(systemDateTime.TimeType.STARTUP)
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
  let source: image.ImageSource | undefined = undefined
  let decoded: image.PixelMap | undefined = undefined
  let output: image.PixelMap | undefined = undefined
  let packer: image.ImagePacker | undefined = undefined
  try {
    const hashStarted = uptime()
    // Hash and decode the same descriptor so replacing the path cannot change the input.
    if (imageFileContentHash(file.fd) !== expectedHash) throw new Error('image_plugin_source_replaced')
    hiTraceMeter.traceByValue('KomaImagePluginInputHashMs', uptime() - hashStarted)
    const decodeStarted = uptime()
    fs.lseek(file.fd, 0, fs.WhenceType.SEEK_SET)
    source = image.createImageSource(file.fd)
    const originalInfo = await source.getImageInfo()
    if (originalInfo.size.width * originalInfo.size.height * 4 > 256 * 1024 * 1024) throw new Error('image_plugin_image_size')
    decoded = await source.createPixelMap({ editable: false, desiredPixelFormat: image.PixelMapFormat.RGBA_8888 })
    const info = await decoded.getImageInfo()
    let width = info.size.width, height = info.size.height
    let pixels = new ArrayBuffer(width * height * 4)
    // Unlike readPixelsToArea (BGRA), full-buffer reads retain this map's RGBA format.
    await decoded.readPixelsToBuffer(pixels)
    if (info.alphaType === image.AlphaType.PREMUL) imagePluginStraightAlpha(new Uint8Array(pixels))
    await decoded.release(); decoded = undefined
    await source.release(); source = undefined
    hiTraceMeter.traceByValue('KomaImagePluginDecodeRgbaMs', uptime() - decodeStarted)
    let changed = false
    let encoding: ImagePluginOutput = { format: 'image/png', quality: 100 }
    for (const plan of plans) {
      const moduleStarted = uptime()
      const module = new util.Base64Helper().decodeSync(plan.moduleBase64)
      const moduleDigest = cryptoFramework.createMd('SHA256')
      moduleDigest.updateSync({ data: module })
      const moduleHash = Array.from(moduleDigest.digestSync().data).map((v: number): string => v.toString(16).padStart(2, '0')).join('')
      if (moduleHash !== plan.moduleSha256) throw new Error('image_plugin_module_changed')
      const runStarted = uptime()
      // Record the module fingerprint, which correlates with the installed
      // plugin version without logging paths, titles, or rule parameters.
      const traceKey = plan.moduleSha256.slice(0, 12)
      hiTraceMeter.traceByValue('KomaImagePluginModuleMs:' + traceKey, runStarted - moduleStarted)
      const result = imagePluginNative.runImageProcessor(module, pixels, width, height, plan.configuration)
      hiTraceMeter.traceByValue('KomaImagePluginRunMs:' + traceKey, uptime() - runStarted)
      hiTraceMeter.traceByValue('KomaImagePluginNativePrepareUs:' + traceKey, result.modulePrepareUs)
      hiTraceMeter.traceByValue('KomaImagePluginInstantiateUs:' + traceKey, result.instantiateUs)
      hiTraceMeter.traceByValue('KomaImagePluginInvokeUs:' + traceKey, result.invokeUs)
      hiTraceMeter.traceByValue('KomaImagePluginAdmissionUs:' + traceKey, result.admissionUs)
      hiTraceMeter.traceByValue('KomaImagePluginNativeCpuUs:' + traceKey, result.nativeCpuUs)
      hiTraceMeter.traceByValue('KomaImagePluginModuleReused:' + traceKey, result.moduleReused ? 1 : 0)
      if (result.reason === 'processor_timeout') return { bytes: new ArrayBuffer(0), extension: '', timedOut: true }
      if (!result.ok) throw new Error('image_plugin_' + result.reason)
      if (!result.changed) continue
      pixels = result.pixels; width = result.width; height = result.height
      changed = true
      encoding = plan.output ?? { format: 'image/png', quality: 100 }
    }
    if (!changed) return { bytes: new ArrayBuffer(0), extension: '' }
    const encodeStarted = uptime()
    output = await image.createPixelMap(pixels, { size: { width, height }, pixelFormat: image.PixelMapFormat.RGBA_8888,
      srcPixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.UNPREMUL, editable: false })
    packer = image.createImagePacker()
    const bytes = await packer.packToData(output, { format: encoding.format, quality: encoding.quality })
    hiTraceMeter.traceByValue('KomaImagePluginEncodeMs', uptime() - encodeStarted)
    return { bytes,
      extension: encoding.format === 'image/jpeg' ? 'jpg' : encoding.format === 'image/webp' ? 'webp' : 'png' }
  } finally {
    try {
      try {
        if (packer !== undefined) await packer.release()
      } finally {
        try {
          if (output !== undefined) await output.release()
        } finally {
          try { if (decoded !== undefined) await decoded.release() } finally {
            if (source !== undefined) await source.release()
          }
        }
      }
    } finally { fs.closeSync(file) }
  }
}

/** Algorithms are downloaded WASM. The host owns decoding, encoding, immutable
 * input identity and the existing managed cache, independently of algorithm type. */
export class ImagePluginService {
  private static inFlight: Map<string, Promise<string>> = new Map()
  private static transforms: Map<string, Promise<string | undefined>> = new Map()
  private static timedOut: Set<string> = new Set()
  private static readonly MAX_RECENT_TIMEOUTS: number = 256
  private static active: number = 0
  private static waiters: Array<() => void> = []
  private static report(plans: ImagePluginPlan[], failed: boolean): void {
    const state = connectImageRuleState()
    const failures: Record<string, string> = {}
    const keys = plans.map((plan: ImagePluginPlan): string => plan.key ?? JSON.stringify([plan.plugin.processor.sha256, plan.plugin.id, plan.plugin.id]))
    const failure = failed ? 'processing_failed' : undefined
    if (keys.every((key: string): boolean => state.processingFailures[key] === failure)) return
    for (const key of Object.keys(state.processingFailures)) if (!keys.includes(key)) failures[key] = state.processingFailures[key]
    for (const plan of plans) {
      const key = plan.key ?? JSON.stringify([plan.plugin.processor.sha256, plan.plugin.id, plan.plugin.id])
      if (failed) failures[key] = 'processing_failed'
    }
    state.processingFailures = failures
  }
  static prepare(path: string, plans: ImagePluginPlan[], cache: RemoteImageCacheStore,
    reuseTimeout: boolean = false): Promise<string> {
    if (plans.length === 0) return Promise.resolve(path)
    const identity = ImagePluginService.identity(plans)
    const pendingKey = JSON.stringify([path, identity, reuseTimeout])
    const pending = ImagePluginService.inFlight.get(pendingKey)
    if (pending) return pending
    const request = ImagePluginService.process(path, plans, identity, cache, reuseTimeout)
    ImagePluginService.inFlight.set(pendingKey, request)
    const retire = (): void => { if (ImagePluginService.inFlight.get(pendingKey) === request) ImagePluginService.inFlight.delete(pendingKey) }
    void request.then(retire, retire)
    return request
  }
  private static identity(plans: ImagePluginPlan[]): string {
    // Catalog names, revisions and unrelated plugins do not change processed pixels.
    return JSON.stringify(plans.map((plan: ImagePluginPlan): string =>
      JSON.stringify([plan.plugin.processor.abi, plan.plugin.processor.sha256, plan.plugin.output, plan.configuration])))
  }
  private static async process(path: string, plans: ImagePluginPlan[], identity: string,
    cache: RemoteImageCacheStore, reuseTimeout: boolean): Promise<string> {
    try {
      const content = await taskpool.execute<[string], string>(imageFileContentHash, path)
      const key = JSON.stringify(['koma-image-v1', content, identity])
      // Reopening the same complete download should keep showing the original
      // after a plugin timeout. Changes to pixels or the plugin plan use a
      // different key. An explicit retry runs normally. Never save a timeout
      // into the image cache as a successful no-op.
      if (reuseTimeout && ImagePluginService.timedOut.has(key)) {
        ImagePluginService.report(plans, true)
        console.info('[ImagePlugin] processing_timeout_reused')
        return path
      }
      let pending = ImagePluginService.transforms.get(key)
      if (pending === undefined) {
        pending = ImagePluginService.transform(path, plans, content, key, cache)
        ImagePluginService.transforms.set(key, pending)
        const current = pending
        const retire = (): void => { if (ImagePluginService.transforms.get(key) === current) ImagePluginService.transforms.delete(key) }
        void pending.then(retire, retire)
      }
      const result = await pending
      ImagePluginService.report(plans, false)
      // A no-op returns the original path either way. Revalidate only when
      // returning processed pixels that belong to the earlier content hash.
      if (result === undefined) return path
      return await taskpool.execute<[string], string>(imageFileContentHash, path) === content ? result : path
    } catch (error) {
      ImagePluginService.report(plans, true)
      console.warn((error as Error).message === 'image_plugin_processor_timeout'
        ? '[ImagePlugin] processing_failed reason=processor_timeout' : '[ImagePlugin] processing_failed')
      return path
    }
  }
  /** @throws 插件处理或缓存写入失败时向外层流程传播，由其回退原图。 */
  private static async transform(path: string, plans: ImagePluginPlan[], content: string, key: string,
    cache: RemoteImageCacheStore): Promise<string | undefined> {
    // The nonempty seed identifies the cached result independently of its
    // encoding. The cache returns the published path with its real extension.
    const cached = await cache.get('image-plugin.jpg', undefined, key)
    if (cached) return cached
    if (await cache.get('image-plugin.nohit', undefined, key + ':nohit')) return undefined
    // Queue before TaskPool: native-slot waiters must not occupy every common
    // worker and delay source HTTP or other foreground work.
    if (ImagePluginService.active >= 2) await new Promise<void>((resolve) => { ImagePluginService.waiters.push(resolve) })
    else ImagePluginService.active += 1
    let result: ProcessedPluginBytes
    try {
      // Only real cache misses send the WASM to a worker. Pass its bytes as
      // Base64 without serializing the entire installed plugin for each page.
      const execution = plans.map((plan: ImagePluginPlan): ImagePluginExecutionPlan => ({
        moduleBase64: plan.plugin.processor.moduleBase64 ?? '',
        moduleSha256: plan.plugin.processor.sha256,
        configuration: JSON.stringify(plan.configuration),
        output: plan.plugin.output,
      }))
      result = await taskpool.execute<[string, ImagePluginExecutionPlan[], string], ProcessedPluginBytes>(
        processImagePlugins, path, execution, content)
    } finally {
      const next = ImagePluginService.waiters.shift()
      if (next) next()
      else ImagePluginService.active -= 1
    }
    if (result.timedOut === true) {
      if (ImagePluginService.timedOut.size >= ImagePluginService.MAX_RECENT_TIMEOUTS) {
        ImagePluginService.timedOut.delete(Array.from(ImagePluginService.timedOut)[0])
      }
      ImagePluginService.timedOut.add(key)
      throw new Error('image_plugin_processor_timeout')
    }
    ImagePluginService.timedOut.delete(key)
    if (result.bytes.byteLength === 0) {
      await cache.put('image-plugin.nohit', undefined, new Uint8Array([1]).buffer as ArrayBuffer, key + ':nohit')
      return undefined
    }
    return await cache.put('image-plugin.' + result.extension, undefined, result.bytes, key)
  }
}
