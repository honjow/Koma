import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { ColorMetrics, UIContext } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import { unreadCoverColor } from '../model/CoverMainColor'

const BADGE_SIZE: number = 20
const BADGE_LABEL_HORIZONTAL_PADDING: number = 12
const BADGE_BACKGROUND_OPACITY: number = 0.8
const BADGE_SHADOW_RADIUS: number = 5
const BADGE_SHADOW_COLOR: ResourceColor = '#99000000'
export const BADGE_INSET: number = 4
export const UNREAD_BADGE_BLUR_RADIUS: number = 10
// The shelf defaults to a translucent surface. Retain the tested, cropped
// frosting for a deliberate change to the grid appearance.
export const LIBRARY_UNREAD_BADGE_FROSTING_ENABLED: boolean = false

export function badgeBackdropHeight(context: UIContext): number {
  return context.px2vp(context.fp2px(BADGE_SIZE))
}

export function badgeBackdropWidth(count: number, context: UIContext): number {
  if (count < 10) return badgeBackdropHeight(context)
  // Native text measurement supplies geometry only; it creates no Text node.
  const textWidth = context.getMeasureUtils().measureText({ textContent: `${count}`,
    fontSize: `${ThemeConstants.FONT_SIZE_TAG}fp`, fontWeight: FontWeight.Medium })
  return Math.max(badgeBackdropHeight(context), context.px2vp(textWidth) + BADGE_LABEL_HORIZONTAL_PADDING)
}

function coverBadgeBackground(color: ResourceColor, context: UIContext): ResourceColor {
  const background = componentColor(color, context)
  return ColorMetrics.rgba(background.red, background.green, background.blue, BADGE_BACKGROUND_OPACITY).color
}

function coverBadgeShadow(context: UIContext): ShadowOptions {
  return { radius: context.vp2px(BADGE_SHADOW_RADIUS), color: BADGE_SHADOW_COLOR, fill: false }
}

interface LibraryCategoryBadgeParams {
  label: string
  context: UIContext
  marqueeStarted: boolean
}

/** Match the unread capsule's material. Category text still owns its measured width and marquee. */
@Builder
export function libraryCategoryBadge($$: LibraryCategoryBadgeParams) {
  Text($$.label)
    .height(badgeBackdropHeight($$.context))
    .constraintSize({ minWidth: badgeBackdropHeight($$.context), maxWidth: '100%' })
    .padding({ left: BADGE_LABEL_HORIZONTAL_PADDING / 2, right: BADGE_LABEL_HORIZONTAL_PADDING / 2 })
    .fontSize(ThemeConstants.FONT_SIZE_TAG)
    .fontWeight(FontWeight.Medium)
    .fontColor(ThemeConstants.TEXT_ON_BRAND)
    .textAlign(TextAlign.Center)
    .maxLines(1)
    .textOverflow({ overflow: TextOverflow.MARQUEE })
    .marqueeOptions({ start: $$.marqueeStarted, step: 0.5, loop: -1, delay: 1000, fromStart: true, fadeout: false })
    .backgroundColor(coverBadgeBackground(ThemeConstants.BRAND_PRIMARY, $$.context))
    .borderRadius(badgeBackdropHeight($$.context) / 2)
    .shadow(coverBadgeShadow($$.context))
}

// Badge owns the digits, visibility and layout. Optional frosting is drawn
// below the Badge. The shadow uses the same capsule geometry in either mode.
// Match ArkUI's numeric badge geometry (one-digit circle, otherwise 6vp padding):
// frameworks/core/components_ng/pattern/badge/badge_layout_algorithm.cpp.
interface LibraryUnreadBadgeBackdropParams {
  count: number | undefined
  context: UIContext
  blurredCover?: image.PixelMap
}

// One object literal passed by reference is required here. A multi-argument
// value builder freezes the old count when Repeat reuses a card: its blur can
// retain the previous width or survive count=0 after the native digits vanish.
@Builder
export function libraryUnreadBadgeBackdrop($$: LibraryUnreadBadgeBackdropParams) {
  if (($$.count ?? 0) > 0) {
    // Badge is the only digit renderer.
    Stack() {
      if ($$.blurredCover !== undefined) {
        Image($$.blurredCover)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
          .interpolation(ImageInterpolation.Medium)
      }
    }
      .width(badgeBackdropWidth($$.count ?? 0, $$.context))
      .height(badgeBackdropHeight($$.context))
      .borderRadius(badgeBackdropHeight($$.context) / 2)
      .clip($$.blurredCover !== undefined)
      // A centered, unfilled shadow adds contrast along the capsule edge.
      .shadow(coverBadgeShadow($$.context))
      .position({ x: BADGE_INSET, y: BADGE_INSET })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }
}

// Shared native Badge configuration for both bookshelf cover presentations.
export function libraryUnreadBadgeOptions(context: UIContext, count: number | undefined, color: ResourceColor,
  coverKey: string = ''): BadgeParamWithNumber {
  const background = (count ?? 0) > 0 ? unreadCoverColor(coverKey, color) : color
  return {
    count: count ?? 0,
    maxCount: 2147483647,
    position: { x: BADGE_INSET, y: BADGE_INSET },
    style: {
      color: ThemeConstants.TEXT_ON_BRAND,
      fontSize: ThemeConstants.FONT_SIZE_TAG,
      fontWeight: FontWeight.Medium,
      badgeSize: BADGE_SIZE,
      // Bypass the 80% tint while waiting. Keep native digits and the separate shadow.
      badgeColor: background === undefined ? Color.Transparent : coverBadgeBackground(background, context),
      borderColor: color,
      borderWidth: 0,
    },
  }
}
