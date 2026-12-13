// Locale lookup per filename dominates large directories on HarmonyOS.
// A line break bounds case context. With embedded breaks, convert one name
// at a time so a title can never shift another page's index.
export function webDavNameKeys(names: string[]): string[] {
  if (names.length === 0) return []
  const separator = '\n'
  const trimmed = names.map((name: string): string => name.trim())
  if (!trimmed.some((name: string): boolean => name.includes(separator))) {
    const folded = trimmed.join(separator).toLocaleLowerCase().split(separator)
    if (folded.length === names.length) return folded
  }
  return trimmed.map((name: string): string => name.toLocaleLowerCase())
}

// Existing shelf and progress IDs use this hash. Search, browse and resume
// must derive the same identity regardless of the current presentation order.
export function webDavResourceHash(value: string): string {
  let hash = 2166136261
  for (let index = 0; index < value.length; index += 1) {
    hash = (hash ^ value.charCodeAt(index)) >>> 0
    hash = Math.imul(hash, 16777619) >>> 0
  }
  return hash.toString(16).padStart(8, '0').slice(-8)
}
