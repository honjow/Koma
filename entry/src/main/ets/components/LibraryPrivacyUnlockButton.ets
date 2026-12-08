import { AppStrings } from '../i18n/AppStrings'
import { KomaIconButton } from './ui/KomaIconButton'

const PRIVACY_UNLOCK_CONTROL_SIZE: number = 64
const PRIVACY_UNLOCK_ICON_SIZE: number = 48

/** The central unlock action shared by locked shelf content and protected routes. */
@ComponentV2
export struct LibraryPrivacyUnlockButton {
  @Require @Param isEnabled: boolean
  @Event action: () => void = () => {}

  build() {
    KomaIconButton({
      icon: $r('sys.symbol.security_shield'),
      accessibilityLabel: AppStrings.get('library_privacy_unlock'),
      kind: 'secondary',
      controlSize: PRIVACY_UNLOCK_CONTROL_SIZE,
      iconSize: PRIVACY_UNLOCK_ICON_SIZE,
      isEnabled: this.isEnabled,
      action: this.action,
    })
  }
}
