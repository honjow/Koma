import { ReaderImageEffects } from '@reader-kit/ui'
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
  if (paper?.tone !== undefined && strength > 0) {
    // Multiplying each channel makes white read as paper without adding light to ink.
    const red = 1 - strength * (1 - paper.tone[0] / 255)
    const green = 1 - strength * (1 - paper.tone[1] / 255)
    const blue = 1 - strength * (1 - paper.tone[2] / 255)
    effects.paperColorFilter = new ColorFilter([
      red, 0, 0, 0, 0,
      0, green, 0, 0, 0,
      0, 0, blue, 0, 0,
      0, 0, 0, 1, 0,
    ])
  }
  return effects
}
