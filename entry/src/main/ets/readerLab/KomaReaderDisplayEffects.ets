import { applyReaderPaperTone, ReaderImageEffects } from '@reader-kit/ui'
import { READER_PAPER_TEXTURE_MAX_STRENGTH, ReaderDisplaySettings, readerDisplayDimOpacity } from '../model/ReaderDisplaySettings'
import { READER_PAPER_TEXTURES } from '../model/ReaderPaperTextures'

export function komaReaderImageEffects(settings: ReaderDisplaySettings, hdrAvailable: boolean): ReaderImageEffects {
  const effects = new ReaderImageEffects()
  effects.hdrBrightness = hdrAvailable && settings.hdrBrightnessEnabled
  effects.grayscale = settings.grayscale
  effects.inverted = settings.inverted
  effects.tint = settings.filterEnabled && settings.alpha > 0
  effects.tintColor = `rgba(${settings.red},${settings.green},${settings.blue},${settings.alpha / 255})`
  effects.blendMode = settings.blendMode === 'multiply' ? BlendMode.MODULATE :
    settings.blendMode === 'screen' ? BlendMode.SCREEN : settings.blendMode === 'overlay' ? BlendMode.OVERLAY :
      settings.blendMode === 'lighten' ? BlendMode.LIGHTEN : settings.blendMode === 'darken' ? BlendMode.DARKEN :
        BlendMode.SRC_OVER
  effects.dimOpacity = readerDisplayDimOpacity(settings)
  const paper = READER_PAPER_TEXTURES.find(option => option.preset === settings.paperTexture)
  const strength = settings.paperTextureStrength / READER_PAPER_TEXTURE_MAX_STRENGTH
  effects.paperTexture = paper?.texture
  effects.paperTextureOpacity = strength
  // Match the canvas and page tone. The same zero strength also disables per-image fibers.
  applyReaderPaperTone(effects, paper?.tone, strength)
  return effects
}
