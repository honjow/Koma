/** Stable display order only; registry/install order remains untouched.
 * List sorts share one zh-CN collator per projection. Recreating collation
 * state per comparison blocks cold start even for a hundred installed sources. */
export function compareSourceNames(leftName: string, leftId: string, rightName: string, rightId: string,
  collator?: Intl.Collator): number {
  const left = leftName.trim().toLowerCase()
  const right = rightName.trim().toLowerCase()
  const byName = collator === undefined ? left.localeCompare(right, 'zh-CN') : collator.compare(left, right)
  if (byName !== 0) return byName
  return leftId < rightId ? -1 : (leftId > rightId ? 1 : 0)
}
