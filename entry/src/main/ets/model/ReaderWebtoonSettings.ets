export const DEFAULT_WEBTOON_WIDTH: number = 100
export const DEFAULT_WEBTOON_TURN_DISTANCE: number = 75
export const WEBTOON_WIDTH_MIN: number = 20
export const WEBTOON_WIDTH_STEP: number = 10
export const WEBTOON_TURN_DISTANCE_MIN: number = 30
export const WEBTOON_TURN_DISTANCE_STEP: number = 5
export const WEBTOON_PERCENT_MAX: number = 100

function normalizePercent(value: number, min: number, step: number, fallback: number): number {
  if (!Number.isFinite(value)) return fallback
  return Math.min(WEBTOON_PERCENT_MAX, Math.max(min, Math.round(value / step) * step))
}

export function normalizeWebtoonWidth(value: number): number {
  return normalizePercent(value, WEBTOON_WIDTH_MIN, WEBTOON_WIDTH_STEP, DEFAULT_WEBTOON_WIDTH)
}

export function normalizeWebtoonTurnDistance(value: number): number {
  return normalizePercent(value, WEBTOON_TURN_DISTANCE_MIN, WEBTOON_TURN_DISTANCE_STEP, DEFAULT_WEBTOON_TURN_DISTANCE)
}
