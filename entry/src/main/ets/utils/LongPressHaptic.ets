import { vibrator } from '@kit.SensorServiceKit'

const LONG_PRESS_HAPTIC_INTENSITY = 25
const LONG_PRESS_HAPTIC_FALLBACK_MS = 8

export function playLongPressHaptic(): void {
  try {
    if (vibrator.isHdHapticSupported()) {
      void vibrator.startVibration({ type: 'preset', effectId: vibrator.HapticFeedback.EFFECT_SOFT,
        count: 1, intensity: LONG_PRESS_HAPTIC_INTENSITY }, { usage: 'physicalFeedback' }).catch(() => {})
    } else {
      void vibrator.startVibration({ type: 'time', duration: LONG_PRESS_HAPTIC_FALLBACK_MS },
        { usage: 'physicalFeedback' }).catch(() => {})
    }
  } catch (_error) {}
}
