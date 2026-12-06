import { ComponentContent, FrameCallback, UIContext } from '@kit.ArkUI'
import { connectLayoutSafeArea } from '../../state/LayoutSafeAreaState'
import { komaMenuOptions } from '../../theme/KomaPopupOptions'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { usesWideTwoColumnLayout } from './WideTwoColumn'
import { KomaVipBadge } from './ConciseListRow'

// Custom title-bar overflow keeps the system's four-dot affordance. Row-level
// actions retain their existing icons; menu content and anchoring are unchanged.
export function komaTitleMoreIcon(): Resource {
  return $r('sys.symbol.dot_grid_2x2')
}

export interface KomaMenuAction {
  label: string
  icon?: Resource
  selected?: boolean
  isEnabled?: boolean
  showVipBadge?: boolean
  children?: KomaMenuAction[]
  childGroups?: KomaMenuGroup[]
  action: () => void
}

export interface KomaMenuGroup {
  id: string
  items: KomaMenuAction[]
}

interface KomaMenuParams { groups: KomaMenuGroup[] }

function hasSubmenu(groups: KomaMenuGroup[]): boolean {
  return groups.some((group: KomaMenuGroup): boolean =>
    group.items.some((item: KomaMenuAction): boolean => item.children !== undefined || item.childGroups !== undefined))
}

class KomaMenuAfterLayout extends FrameCallback {
  private open: () => void
  constructor(open: () => void) { super(); this.open = open }
  onIdle(_timeLeftInNano: number): void { this.open() }
}

// Delayed submenu and custom row callbacks need a component-owned builder context.
// Flat text menus retain their original builder and lifecycle below.
@ComponentV2
struct KomaNestedMenu {
  @Param groups: KomaMenuGroup[] = []

  @Builder
  private VipMenuLabel(label: string) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Text(label)
        .fontSize($r('sys.float.Body_L'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .flexShrink(1)
      KomaVipBadge()
    }.constraintSize({ minHeight: 48 }).padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
  }

  @Builder
  private Choice(child: KomaMenuAction) {
    MenuItem({ content: child.label }).selected(child.selected ?? false)
      .selectIcon(child.selected !== undefined).enabled(child.isEnabled ?? true).onClick(child.action)
  }

  @Builder
  private Choices(item: KomaMenuAction) {
    Menu() {
      if (item.childGroups !== undefined) {
        ForEach(item.childGroups, (group: KomaMenuGroup) => {
          MenuItemGroup() {
            ForEach(group.items, (child: KomaMenuAction) => { this.Choice(child) },
              (child: KomaMenuAction, index: number) => `${index}:${child.label}`)
          }
        }, (group: KomaMenuGroup) => group.id)
      } else {
        ForEach(item.children ?? [], (child: KomaMenuAction) => { this.Choice(child) },
          (child: KomaMenuAction, index: number) => `${index}:${child.label}`)
      }
    }
  }

  @Builder
  private Action(item: KomaMenuAction) {
    if (item.children !== undefined || item.childGroups !== undefined) {
      MenuItem({ content: item.label, builder: () => { this.Choices(item) } })
        .enabled(item.isEnabled ?? true)
    } else if (item.showVipBadge === true) {
      MenuItem(() => { this.VipMenuLabel(item.label) }).enabled(item.isEnabled ?? true).onClick(item.action)
    } else {
      MenuItem({ content: item.label, startIcon: item.icon }).selected(item.selected ?? false)
        .selectIcon(item.selected !== undefined).enabled(item.isEnabled ?? true).onClick(item.action)
    }
  }

  build() {
    Menu() {
      if (this.groups.length === 1) {
        ForEach(this.groups[0].items, (item: KomaMenuAction) => { this.Action(item) },
          (item: KomaMenuAction, index: number) => `${index}:${item.label}`)
      } else {
        ForEach(this.groups, (group: KomaMenuGroup) => {
          MenuItemGroup() {
            ForEach(group.items, (item: KomaMenuAction) => { this.Action(item) },
              (item: KomaMenuAction, index: number) => `${index}:${item.label}`)
          }
        }, (group: KomaMenuGroup) => group.id)
      }
    }.subMenuExpandingMode(SubMenuExpandingMode.STACK_EXPAND)
  }
}

@Builder
function KomaMenuContent(params: KomaMenuParams) {
  if (hasSubmenu(params.groups) || params.groups.some((group: KomaMenuGroup): boolean =>
    group.items.some((item: KomaMenuAction): boolean => item.showVipBadge === true))) {
    KomaNestedMenu({ groups: params.groups })
  } else {
    Menu() {
      if (params.groups.length === 1) {
        ForEach(params.groups[0].items, (item: KomaMenuAction) => {
          MenuItem({ content: item.label }).selected(item.selected ?? false)
            .selectIcon(item.selected !== undefined).enabled(item.isEnabled ?? true).onClick(item.action)
        }, (item: KomaMenuAction, index: number) => `${index}:${item.label}`)
      } else {
        ForEach(params.groups, (group: KomaMenuGroup) => {
          MenuItemGroup() {
            // Keep arrays on the ComponentContent parameter object, as in the
            // original library menu. An array passed through a nested @Builder
            // is not a usable ForEach data source on the device runtime.
            ForEach(group.items, (item: KomaMenuAction) => {
              MenuItem({ content: item.label }).selected(item.selected ?? false)
                .selectIcon(item.selected !== undefined).enabled(item.isEnabled ?? true).onClick(item.action)
            }, (item: KomaMenuAction, index: number) => `${index}:${item.label}`)
          }
        }, (group: KomaMenuGroup) => group.id)
      }
    }
  }
}

// The library title menus and detail overflow share the same native anchored
// menu, system material and disposal lifecycle. Groups add native separators,
// not another page. Material is mandatory here so consumers cannot omit it.
export class KomaMenuController {
  private content?: ComponentContent<KomaMenuParams> = undefined
  private context?: UIContext = undefined
  private pending: boolean = false
  private requestId: number = 0

  private release(content: ComponentContent<KomaMenuParams>): void {
    if (this.content !== content) return
    this.content = undefined
    this.context = undefined
    content.dispose()
  }

  close(): void {
    this.requestId++
    this.pending = false
    const content = this.content
    if (content !== undefined) {
      void this.context?.getPromptAction().closeMenu(content).catch(() => { this.release(content) })
    }
  }

  open(context: UIContext, targetId: string, groups: () => KomaMenuGroup[], onError: () => void,
    prepareTarget?: () => boolean): void {
    if (this.content !== undefined || this.pending) return
    const requestId = ++this.requestId
    this.pending = true
    // HDS may rearrange its action nodes while detail availability changes.
    // Resolve the current native node and actions after layout, not the old
    // inspector-id target captured during that update. No timed delay.
    const openWhenLaidOut = (): void => {
      if (requestId !== this.requestId) return
      this.pending = false
      this.openAfterLayout(context, targetId, groups(), onError)
    }
    context.postFrameCallback(new KomaMenuAfterLayout((): void => {
      if (requestId !== this.requestId) return
      if (prepareTarget === undefined) {
        openWhenLaidOut()
      } else if (prepareTarget()) {
        // A measured proxy needs a layout pass after its bounds change.
        context.postFrameCallback(new KomaMenuAfterLayout(openWhenLaidOut))
      } else {
        this.pending = false
        onError()
      }
    }))
  }

  private openAfterLayout(context: UIContext, targetId: string, groups: KomaMenuGroup[], onError: () => void): void {
    const visibleGroups = groups.filter((group: KomaMenuGroup): boolean => group.items.length > 0)
    if (visibleGroups.length === 0) return
    const params: KomaMenuParams = { groups: visibleGroups }
    try {
      const target = context.getFrameNodeById(targetId)
      if (target === null) { onError(); return }
      const content = new ComponentContent<KomaMenuParams>(context,
        wrapBuilder<[KomaMenuParams]>(KomaMenuContent), params)
      this.content = content
      this.context = context
      // Leave room for the original stack when the right-aligned parent scales down.
      // An explicit offset replaces ArkUI's default 8vp gap below the anchor.
      const offset: Position | undefined = hasSubmenu(visibleGroups) &&
        usesWideTwoColumnLayout(connectLayoutSafeArea().windowWidthVp)
        ? { x: -ThemeConstants.SPACE_MD, y: ThemeConstants.SPACE_SM } : undefined
      void context.getPromptAction().openMenu(content, { id: target.getUniqueId() }, komaMenuOptions({
        placement: Placement.BottomRight,
        offset: offset,
        onDisappear: (): void => { this.release(content) },
      })).catch((): void => { this.release(content); onError() })
    } catch (_error) { onError() }
  }
}
