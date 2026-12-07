export function isActivePro(active: boolean, expiresAt: number, now: number = Date.now()): boolean {
  return active && (expiresAt === 0 || expiresAt > now)
}
