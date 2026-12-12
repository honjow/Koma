// NAPI supplied by reader-enhancement-c161518.har. Keep the binding in sync when upgrading the HAR.
export interface NativeSuperResolutionPrepareResult {
  backend: string
  modelLoadMs: number
}

export interface NativeSuperResolutionResult {
  pixels: ArrayBuffer
  backend: string
  modelLoadMs: number
  inferenceMs: number
  tileCount: number
}

export interface NativeSuperResolutionCapabilities {
  vulkanAvailable: boolean
  gpuCount: number
  vulkanApiVersion: number
  gpuName: string
  ncnnVersion: string
}

export interface NativeComicRegionDetection {
  points: number[]
  score: number
  classId: number
  label: string
}

export interface NativeComicRegionDetectionResult {
  regions: NativeComicRegionDetection[]
  backend: string
  modelLoadMs: number
  inferenceMs: number
}

export interface NativeComicInpaintingResult {
  pixels: ArrayBuffer
  backend: string
  modelLoadMs: number
  preprocessingMs: number
  inferenceMs: number
  postprocessingMs: number
  inferenceWidth: number
  inferenceHeight: number
}

export interface NativeComicTextMaskResult {
  mask: ArrayBuffer
  secondaryMask?: ArrayBuffer
  backend: string
  modelLoadMs: number
  preprocessingMs: number
  inferenceMs: number
  postprocessingMs: number
  resultMarshallingMs: number
  maskedPixels: number
  secondaryMaskedPixels: number
}

export interface NativeComicTextRecognitionResult {
  text: string
  score: number
  backend: string
  modelLoadMs: number
  preprocessingMs: number
  inferenceMs: number
  decodingMs: number
}

export interface ReaderEnhancement {
  prepareModel(
    paramPath: string,
    modelPath: string,
    modelKind: number,
    backendPreference: number,
    tileSize: number,
    prepadding: number,
    threads: number,
    inputName: string,
    outputName: string,
  ): Promise<NativeSuperResolutionPrepareResult>

  upscaleRgba(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    modelKind: number,
    backendPreference: number,
    tileSize: number,
    prepadding: number,
    threads: number,
    inputName: string,
    outputName: string,
    requestId: number,
    effectStrengthPercent: number,
  ): Promise<NativeSuperResolutionResult>

  prepareMindSporeModel(
    modelPath: string,
    modelKind: number,
  ): Promise<NativeSuperResolutionPrepareResult>

  upscaleMindSporeRgba(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    modelPath: string,
    modelKind: number,
    requestId: number,
    effectStrengthPercent: number,
  ): Promise<NativeSuperResolutionResult>

  setRequestActive(requestId: number, active: boolean): void

  setInteractionPaused(paused: boolean): void

  getCapabilities(): NativeSuperResolutionCapabilities

  detectComicRegions(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    confidenceThreshold: number,
    threads: number,
  ): Promise<NativeComicRegionDetectionResult>

  inpaintComicRegion(
    pixels: ArrayBuffer,
    mask: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    threads: number,
    inputBgra: boolean,
  ): Promise<NativeComicInpaintingResult>

  inferComicTextMask(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    threshold: number,
    threads: number,
    inputBgra: boolean,
    secondaryThreshold: number,
  ): Promise<NativeComicTextMaskResult>

  recognizeComicText(
    pixels: ArrayBuffer,
    width: number,
    height: number,
    stride: number,
    paramPath: string,
    modelPath: string,
    dictionaryPath: string,
    rotateCounterClockwise: boolean,
    threads: number,
  ): Promise<NativeComicTextRecognitionResult>
}

declare const nativeRuntime: ReaderEnhancement
export default nativeRuntime
