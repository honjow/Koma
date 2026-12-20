import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { BlurStrategy, hdsMaterial, HdsNavigationTitleBarStyle, ScrollEffectType,
  SystemMaterialParams, TitleBarStyleOptions } from '@kit.UIDesignKit'
import { MaterialLevel } from '../model/AppearancePreferenceValues'
import { connectAppearanceState } from '../state/AppearanceState'

export function komaDeviceMaterialPreset(): MaterialLevel {
  if (deviceInfo.apiAvailable('26.0.0')) {
    try {
      const tier = uiMaterial.getGlobalMaterialLevel()
      if (tier === uiMaterial.MaterialLevel.GENTLE || tier === uiMaterial.MaterialLevel.SMOOTH) {
        return MaterialLevel.OFF
      }
    } catch (_) {
      // Keep the existing default if the device cannot report a tier.
    }
  }
  return MaterialLevel.ADAPTIVE
}

// This choice belongs to the device. Read it at the surface that paints the effect,
// so a retained tab can update without replacing its content or losing scroll state.
export function komaBlurDisabled(): boolean {
  return connectAppearanceState().materialLevel === MaterialLevel.OFF
}

// A lighter immersive style still refracts the content behind a popup. Only
// adaptive popups should inherit glass. LIGHT uses ArkUI's regular component blur.
export function komaPopupBlurStyle(): BlurStyle | undefined {
  const level = connectAppearanceState().materialLevel
  if (level === MaterialLevel.LIGHT) return BlurStyle.COMPONENT_REGULAR
  if (level === MaterialLevel.OFF) return BlurStyle.NONE
  return undefined
}

// SMOOTH paints a flat translucent bar even on glass-capable devices. GENTLE
// is the lighter HDS glass. Never promote a device already on the lowest tier.
let lightHdsLevel: hdsMaterial.MaterialLevel | undefined

function resolveLightHdsLevel(): hdsMaterial.MaterialLevel {
  if (lightHdsLevel !== undefined) return lightHdsLevel
  try {
    const immersive = hdsMaterial.getSystemMaterialTypes().includes(hdsMaterial.MaterialType.IMMERSIVE)
    const low = deviceInfo.apiAvailable('26.0.0') && uiMaterial.getGlobalMaterialLevel() === uiMaterial.MaterialLevel.SMOOTH
    lightHdsLevel = immersive && !low ? hdsMaterial.MaterialLevel.GENTLE : hdsMaterial.MaterialLevel.SMOOTH
    return lightHdsLevel
  } catch (_) {
    // Keep the previous fallback on an unavailable capability query. Retry next time.
    return hdsMaterial.MaterialLevel.SMOOTH
  }
}

export function komaHdsMaterial(): SystemMaterialParams {
  const level = connectAppearanceState().materialLevel
  return {
    materialType: level === MaterialLevel.OFF ? hdsMaterial.MaterialType.NONE : hdsMaterial.MaterialType.ADAPTIVE,
    materialLevel: level === MaterialLevel.LIGHT ? resolveLightHdsLevel() : hdsMaterial.MaterialLevel.ADAPTIVE,
  }
}

// Blur is independent of alpha. Keep the native button fills and title fade:
// a solid scrolling background cuts off covers before they reach the top edge.
export function komaTitleBarStyle(titleColor?: ResourceColor, scroll: boolean = true): TitleBarStyleOptions {
  const disableBlur = komaBlurDisabled()
  const style: HdsNavigationTitleBarStyle = {}
  if (titleColor !== undefined) style.contentStyle = { titleStyle: { mainTitleColor: titleColor } }
  if (disableBlur) style.backgroundStyle = { blurRadius: 0 }
  return {
    systemMaterialEffect: komaHdsMaterial(),
    blurStrategy: disableBlur ? BlurStrategy.DISABLE : BlurStrategy.ENABLE,
    scrollEffectOpts: { enableScrollEffect: scroll, scrollEffectType: ScrollEffectType.GRADIENT_BLUR },
    originalStyle: disableBlur || titleColor !== undefined ? style : undefined,
    scrollEffectStyle: disableBlur || titleColor !== undefined ? style : undefined,
  }
}

export function komaTitleActionsStyle(): TitleBarStyleOptions {
  const style: HdsNavigationTitleBarStyle = { backgroundStyle: { backgroundColor: Color.Transparent } }
  return { blurStrategy: BlurStrategy.DISABLE, systemMaterialEffect: komaHdsMaterial(), originalStyle: style }
}

// The application enables immersive controls in module.json5. An omitted
// material inherits that choice. Only Material.empty opts out on API 26.
export function komaEmptyMaterial(): uiMaterial.Material | undefined {
  if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.Material.empty
  return undefined
}

// ArkUI's device level is read-only. Soften the refraction on floating controls
// by one style step. Menus, dialogs and sheets use komaPopupBlurStyle instead.
export function komaGlass(options: uiMaterial.ImmersiveOptions): uiMaterial.Material | undefined {
  if (deviceInfo.apiAvailable('26.0.0')) {
    const level = connectAppearanceState().materialLevel
    if (level === MaterialLevel.OFF) return uiMaterial.Material.empty
    if (level === MaterialLevel.LIGHT) {
      let style = options.style
      if (style === uiMaterial.ImmersiveStyle.ULTRA_THIN) style = uiMaterial.ImmersiveStyle.THIN
      else if (style === uiMaterial.ImmersiveStyle.THIN) style = uiMaterial.ImmersiveStyle.REGULAR
      return new uiMaterial.ImmersiveMaterial({ style: style, materialColor: options.materialColor,
        colorInvert: options.colorInvert, applyShadow: false, interactive: false, lightEffect: null })
    }
    return new uiMaterial.ImmersiveMaterial(options)
  }
  return undefined
}

export function komaShelfChipMaterial(accent?: ResourceColor): uiMaterial.Material | undefined {
  if (deviceInfo.apiAvailable('26.0.0')) {
    if (!komaBlurDisabled() && uiMaterial.isImmersiveMaterialSupported()) {
      return komaGlass({ style: uiMaterial.ImmersiveStyle.THIN, materialColor: accent,
        colorInvert: accent === undefined, applyShadow: accent === undefined, interactive: true })
    }
  }
  return undefined
}

export class KomaControlMaterial implements AttributeModifier<CommonAttribute> {
  private readonly material?: uiMaterial.Material

  constructor(material?: uiMaterial.Material) {
    this.material = material
  }

  applyNormalAttribute(control: CommonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) control.systemMaterial(this.material)
  }
}

const inheritedControl = new KomaControlMaterial()
const plainControl = new KomaControlMaterial(komaEmptyMaterial())

export function komaControlMaterial(): KomaControlMaterial {
  return komaBlurDisabled() ? plainControl : inheritedControl
}
