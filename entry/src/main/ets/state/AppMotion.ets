import { AnimationSpeed } from '../model/AppearancePreferenceValues'
import { connectAppearanceState } from './AppearanceState'

// Take one profile per transition. The reader's page turn, ArkUI controls
// and the independent layout motion off/synchronized/staggered choice
// never inherit an application-wide clock.
export class AppMotion {
  private readonly durationFactor: number
  private readonly staggerFactor: number
  readonly response: number
  readonly damping: number

  constructor(duration: number, stagger: number, response: number, damping: number) {
    this.durationFactor = duration
    this.staggerFactor = stagger
    this.response = response
    this.damping = damping
  }

  duration(ms: number): number { return Math.round(ms * this.durationFactor) }
  delay(ms: number): number { return Math.round(ms * this.staggerFactor) }
}

const ELEGANT = new AppMotion(1.28, 1.18, 0.62, 0.86)
const BALANCED = new AppMotion(1, 1, 0.50, 0.84)
const FAST = new AppMotion(0.72, 0.68, 0.36, 0.88)

export function appMotion(): AppMotion {
  const speed = connectAppearanceState().animationSpeed
  if (speed === AnimationSpeed.ELEGANT) return ELEGANT
  if (speed === AnimationSpeed.FAST) return FAST
  return BALANCED
}
