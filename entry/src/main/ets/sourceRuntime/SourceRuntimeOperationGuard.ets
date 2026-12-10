// The UI runtime owns these callbacks; WASM receives only an opaque ID in its
// host context. A retired search cannot start another HTTP hop even if its
// worker was already waiting for a native runtime slot when the route changed.
let sequence: number = 0
const guards: Map<string, () => boolean> = new Map<string, () => boolean>()
const observedChallenges: Map<string, number> = new Map<string, number>()
const automaticProbes: Set<string> = new Set<string>()

export function newSourceRuntimeOperationGuardId(): string {
  sequence += 1
  return `search-${sequence}`
}

export function registerSourceRuntimeOperationGuard(id: string, current: () => boolean): () => void {
  guards.set(id, current)
  return (): void => {
    if (guards.get(id) === current) guards.delete(id)
  }
}

export function sourceRuntimeOperationIsCurrent(id: string | undefined): boolean {
  if (id === undefined) return true
  const current = guards.get(id)
  if (current === undefined) return false
  try { return current() } catch (_error) { return false }
}

/** Lives across the individual HTTP guards installed by the probe's WASM calls. */
export function markAutomaticSourceProbe(id: string, automatic: boolean): () => void {
  if (automatic) automaticProbes.add(id)
  return (): void => { automaticProbes.delete(id) }
}

export function isAutomaticSourceProbe(id: string | undefined): boolean {
  return id !== undefined && automaticProbes.has(id)
}

/** Opt-in evidence for a health probe, even if its WASM returns a generic error. */
export function trackSourceRuntimeChallenge(id: string): () => void {
  observedChallenges.set(id, 0)
  return (): void => { observedChallenges.delete(id) }
}

export function recordSourceRuntimeChallenge(id: string | undefined, status: number = 0): void {
  if (id !== undefined && observedChallenges.has(id)) observedChallenges.set(id, status)
}

export function sourceRuntimeChallengeStatus(id: string | undefined): number {
  return id === undefined ? 0 : observedChallenges.get(id) ?? 0
}

export function hasSourceChallengeHeader(value: Object | undefined): boolean {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return false
  const headers = value as Record<string, Object | string | number | boolean | null>
  const name = Object.keys(headers).find((key: string): boolean => key.toLowerCase() === 'cf-mitigated')
  const raw = name === undefined ? undefined : headers[name]
  const values = Array.isArray(raw) ? raw as string[] : undefined
  const marker = values?.length === 1 ? values[0] : raw
  return typeof marker === 'string' && marker.trim() === 'challenge'
}
