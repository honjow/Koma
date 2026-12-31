// HDS 标题栏和正文分别挂载，只有同一路由的列表才能处理该搜索框。
// dragRevision 只使本次延时聚焦失效，不改变下次展开或详情返场的焦点请求。
export interface ScrollSearch {
  readonly searchFocused: boolean
  dragRevision: number
}

// 每个表单滚动容器独立持有。延迟到来的旧输入框失焦不能覆盖新输入框。
export class FormInputFocus {
  private owner?: Object

  focus(field: Object): void {
    this.owner = field
  }

  blur(field: Object): void {
    if (this.owner === field) this.owner = undefined
  }

  get focused(): boolean {
    return this.owner !== undefined
  }
}

// clearFocus 会清整页焦点。只接纵向正文和实际承载作品、搜索结果的横向容器的
// onWillStartDragging，以及 PullRefresh 手动接管的 onPullStart。标签、工具条、
// 输入框内部滚动、点击、定位、程序刷新和键盘避让均不触发。
export function dismissInputOnDrag(ui: UIContext, search?: ScrollSearch, form?: FormInputFocus): void {
  if (search) search.dragRevision++
  if (search?.searchFocused || form?.focused) ui.getFocusController().clearFocus()
}
