import { FrameCallback } from '@kit.ArkUI'

export class UiLayoutFrame extends FrameCallback {
  private readonly callback: () => void

  constructor(callback: () => void) {
    super()
    this.callback = callback
  }

  onFrame(_frameTimeInNano: number): void { this.callback() }

  onIdle(_timeLeftInNano: number): void {}
}
