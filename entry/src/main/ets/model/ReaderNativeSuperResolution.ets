// Ported from NextE; Koma owns processing preferences, model files and cache.
import { pauseReaderEnhancement, readerEnhancementRuntime } from './ReaderEnhancementRuntime'
import type { NativeSuperResolutionPrepareResult, NativeSuperResolutionResult, NativeSuperResolutionCapabilities } from 'libreader_enhancement.so'

export enum ReaderNativeModelKind {
  WAIFU2X = 0,
  REAL_ESRGAN = 1,
  LUMINANCE = 2,
  REAL_CUGAN = 3,
  WAIFU2X_CUNET = 4,
  WAIFU2X_CUNET_NOISE2 = 5,
  MANGAJANAI_12 = 6,
}

export enum ReaderNativeBackendPreference {
  AUTO = 0,
  VULKAN = 1,
  CPU = 2,
}

export class ReaderNativeSuperResolutionConfig {
  modelKind: number = ReaderNativeModelKind.WAIFU2X
  backendPreference: number = ReaderNativeBackendPreference.AUTO
  tileSize: number = 142
  prepadding: number = 7
  threads: number = 2
  inputName: string = 'Input1'
  outputName: string = 'Eltwise4'
  effectStrengthPercent: number = 100
}

export class ReaderNativeSuperResolutionResult {
  pixels: ArrayBuffer = new ArrayBuffer(0)
  backend: string = ''
  modelLoadMs: number = 0
  inferenceMs: number = 0
  tileCount: number = 0
}

export class ReaderNativeSuperResolutionPrepareResult {
  backend: string = ''
  modelLoadMs: number = 0
}

export class ReaderNativeSuperResolutionCapabilities {
  vulkanAvailable: boolean = false
  gpuCount: number = 0
  vulkanApiVersion: number = 0
  gpuName: string = ''
  ncnnVersion: string = ''
}

/** Typed ArkTS boundary for the asynchronous ncnn NAPI worker. */
export class ReaderNativeSuperResolution {
  /** @throws 原生库不可用时向能力查询方传播，不能伪造设备能力。 */
  static capabilities(): ReaderNativeSuperResolutionCapabilities {
    const native: NativeSuperResolutionCapabilities = readerEnhancementRuntime().getCapabilities()
    const result: ReaderNativeSuperResolutionCapabilities =
      new ReaderNativeSuperResolutionCapabilities()
    result.vulkanAvailable = native.vulkanAvailable
    result.gpuCount = native.gpuCount
    result.vulkanApiVersion = native.vulkanApiVersion
    result.gpuName = native.gpuName
    result.ncnnVersion = native.ncnnVersion
    return result
  }

  /** @throws 载库或模型准备失败时，交给超分服务处理准备失败。 */
  static async prepareModel(
    paramPath: string,
    modelPath: string,
    config: ReaderNativeSuperResolutionConfig,
  ): Promise<ReaderNativeSuperResolutionPrepareResult> {
    const native: NativeSuperResolutionPrepareResult = await readerEnhancementRuntime().prepareModel(
      paramPath,
      modelPath,
      config.modelKind,
      config.backendPreference,
      config.tileSize,
      config.prepadding,
      config.threads,
      config.inputName,
      config.outputName,
    )
    const result: ReaderNativeSuperResolutionPrepareResult =
      new ReaderNativeSuperResolutionPrepareResult()
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    return result
  }

  /** @throws 载库或推理失败时，交给超分服务保留原图。 */
  static async upscaleRgba(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    config: ReaderNativeSuperResolutionConfig,
    requestId: number,
  ): Promise<ReaderNativeSuperResolutionResult> {
    const native: NativeSuperResolutionResult = await readerEnhancementRuntime().upscaleRgba(
      pixels,
      width,
      height,
      stride,
      paramPath,
      modelPath,
      config.modelKind,
      config.backendPreference,
      config.tileSize,
      config.prepadding,
      config.threads,
      config.inputName,
      config.outputName,
      requestId,
      config.effectStrengthPercent,
    )
    const result: ReaderNativeSuperResolutionResult = new ReaderNativeSuperResolutionResult()
    result.pixels = native.pixels
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    result.inferenceMs = native.inferenceMs
    result.tileCount = native.tileCount
    return result
  }

  /** @throws NNRT 模型准备失败时，交由超分服务尝试原有后备路径。 */
  static async prepareMindSporeModel(
    modelPath: string,
    modelKind: number,
  ): Promise<ReaderNativeSuperResolutionPrepareResult> {
    const native: NativeSuperResolutionPrepareResult =
      await readerEnhancementRuntime().prepareMindSporeModel(modelPath, modelKind)
    const result: ReaderNativeSuperResolutionPrepareResult =
      new ReaderNativeSuperResolutionPrepareResult()
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    return result
  }

  /** @throws NNRT 推理失败时，交由超分服务尝试原有后备路径。 */
  static async upscaleMindSporeRgba(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    modelPath: string,
    modelKind: number,
    requestId: number,
    effectStrengthPercent: number = 100,
  ): Promise<ReaderNativeSuperResolutionResult> {
    const native: NativeSuperResolutionResult = await readerEnhancementRuntime().upscaleMindSporeRgba(
      pixels,
      width,
      height,
      stride,
      modelPath,
      modelKind,
      requestId,
      effectStrengthPercent,
    )
    const result: ReaderNativeSuperResolutionResult = new ReaderNativeSuperResolutionResult()
    result.pixels = native.pixels
    result.backend = native.backend
    result.modelLoadMs = native.modelLoadMs
    result.inferenceMs = native.inferenceMs
    result.tileCount = native.tileCount
    return result
  }

  static setRequestActive(requestId: number, active: boolean): void {
    if (requestId <= 0) {
      return
    }
    try {
      readerEnhancementRuntime().setRequestActive(requestId, active)
    } catch (_error) {
      // The enhancement NAPI is optional at runtime; a failed or missing native
      // module must never throw from a Reader page-change observer.
    }
  }

  static setInteractionPaused(paused: boolean): void {
    pauseReaderEnhancement(paused)
  }
}
