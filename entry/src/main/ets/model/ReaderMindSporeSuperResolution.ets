// Ported from NextE; Koma owns processing preferences, model files and cache.
import { taskpool } from '@kit.ArkTS'
import lazy { mindSporeLite } from '@kit.MindSporeLiteKit'
import { ReaderNativeSuperResolution } from './ReaderNativeSuperResolution'

const BACKEND_NAME: string = 'nnrt'

export class ReaderMindSporeSuperResolutionPrepareResult {
  backend: string = BACKEND_NAME
  modelLoadMs: number = 0
}

export class ReaderMindSporeSuperResolutionResult {
  pixels: ArrayBuffer = new ArrayBuffer(0)
  backend: string = BACKEND_NAME
  modelLoadMs: number = 0
  inferenceMs: number = 0
  tileCount: number = 0
}

// Only availability crosses this boundary. Model preparation has
// always passed a path and a model kind to native code, never an ArkTS device ID.
@Concurrent
function queryReaderAccelerator(): boolean {
  const devices = mindSporeLite.getAllNNRTDeviceDescriptions()
  return devices.some((device: mindSporeLite.NNRTDeviceDescription): boolean =>
    device.deviceType() === mindSporeLite.NNRTDeviceType.NNRTDEVICE_ACCELERATOR)
}

/**
 * Fixed-shape model runner for HarmonyOS NNRT accelerators.
 *
 * Model loading, tile prediction, preprocessing, and stitching run in one native background task. This keeps the
 * ArkTS event loop responsive while preserving per-request cancellation and interaction-pause checks.
 */
export class ReaderMindSporeSuperResolution {
  private static available?: boolean
  private static pending?: Promise<boolean>

  static acceleratorAvailable(): boolean {
    if (ReaderMindSporeSuperResolution.available === undefined) {
      ReaderMindSporeSuperResolution.available = queryReaderAccelerator()
    }
    return ReaderMindSporeSuperResolution.available
  }

  // Probe once on the first compatible model request, never from the bookcase.
  // An unavailable worker must not disable a functioning device.
  static async prepareAccelerator(): Promise<boolean> {
    if (ReaderMindSporeSuperResolution.available !== undefined) return ReaderMindSporeSuperResolution.available
    if (ReaderMindSporeSuperResolution.pending !== undefined) return ReaderMindSporeSuperResolution.pending
    const pending = ReaderMindSporeSuperResolution.probeAccelerator()
    ReaderMindSporeSuperResolution.pending = pending
    try {
      return await pending
    } finally {
      ReaderMindSporeSuperResolution.pending = undefined
    }
  }

  private static async probeAccelerator(): Promise<boolean> {
    try {
      const available = await taskpool.execute(queryReaderAccelerator) as boolean
      if (ReaderMindSporeSuperResolution.available === undefined) ReaderMindSporeSuperResolution.available = available
      return ReaderMindSporeSuperResolution.available
    } catch (_error) {
      return ReaderMindSporeSuperResolution.acceleratorAvailable()
    }
  }

  /** @throws NNRT 模型准备失败时返回上层处理后备模型。 */
  static async prepareModel(
    modelPath: string,
    modelKind: number,
  ): Promise<ReaderMindSporeSuperResolutionPrepareResult> {
    const native = await ReaderNativeSuperResolution.prepareMindSporeModel(
      modelPath,
      modelKind,
    )
    const result: ReaderMindSporeSuperResolutionPrepareResult =
      new ReaderMindSporeSuperResolutionPrepareResult()
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    return result
  }

  /** @throws 缓冲区非法或 NNRT 推理失败时返回上层处理后备方案。 */
  static async upscaleRgba(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    modelPath: string,
    modelKind: number,
    requestId: number,
    effectStrengthPercent: number = 100,
  ): Promise<ReaderMindSporeSuperResolutionResult> {
    if (width <= 0 || height <= 0 || stride < width * 4 ||
      pixels.byteLength < stride * height) {
      throw new Error('invalid NNRT super-resolution image buffer')
    }
    const native = await ReaderNativeSuperResolution.upscaleMindSporeRgba(
      pixels,
      width,
      height,
      stride,
      modelPath,
      modelKind,
      requestId,
      effectStrengthPercent,
    )
    const result: ReaderMindSporeSuperResolutionResult =
      new ReaderMindSporeSuperResolutionResult()
    result.pixels = native.pixels
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    result.inferenceMs = native.inferenceMs
    result.tileCount = native.tileCount
    return result
  }
}
