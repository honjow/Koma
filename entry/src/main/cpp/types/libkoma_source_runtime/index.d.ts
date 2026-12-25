// Matches the exports registered by source_runtime_sample.cpp.
export interface ImageProcessorResult {
  ok: boolean
  changed: boolean
  width: number
  height: number
  pixels: ArrayBuffer
  reason: string
  moduleReused: boolean
  modulePrepareUs: number
  instantiateUs: number
  invokeUs: number
  admissionUs: number
  nativeCpuUs: number
}

export interface SourceBrowserHttpTiming {
  dnsTiming: number
  tcpTiming: number
  tlsTiming: number
  firstReceiveTiming: number
  totalFinishTiming: number
}

export interface SourceBrowserHttpResult {
  eligible: boolean
  cancelled: boolean
  code: number
  status: number
  body: string
  headers: string[]
  performanceTiming: SourceBrowserHttpTiming
  createdConnections: number
}

export interface JavaRegexResultData { valid: boolean; texts: string[] }
export interface JavaRegexResult { ok: boolean; data: JavaRegexResultData }
export type SourceRuntimeHttpTransport = (requestJson: string, httpContextJson?: string) => Promise<string>
export type NativeBytes = Uint8Array | Uint8ClampedArray | ArrayBuffer

export function hello(): string
export function add(a: number, b: number): number
export function runJsonCall(requestJson: string): string
export function runJsonCallFromBytes(requestJson: string, wasmBytes: NativeBytes,
  httpContextJson?: string, sourceId?: string, localCover?: boolean, maxSameSource?: number): string
export function payloadByteLimit(): number
export function runImageProcessor(module: NativeBytes, pixels: NativeBytes, width: number, height: number,
  configuration: string, sourceOwned?: boolean): ImageProcessorResult
export function inspectImageProcessor(module: NativeBytes, sourceOwned?: boolean): string
export function configureHttpTransport(transport: SourceRuntimeHttpTransport): boolean
export function javaRegex(pattern: string, texts: string[]): Promise<JavaRegexResult>
export function sourceBrowserHttp(id: string, url: string, headers: string[], timeout: number,
  profile: string): Promise<SourceBrowserHttpResult>
export function cancelSourceBrowserHttp(id: string): void
export function sourcePackageFilesMatch(paths: string[], expectedByteCounts: number[]): boolean
