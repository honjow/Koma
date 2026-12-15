import type { LibraryTitle } from './ComicModels'

// 书架按标题、书架搜索同分结果和阅读器的下一本共用完整书名。
// 由系统逐段比较数字，保留社团名等前缀。每批只创建一个比较器。
export class LibraryTitleOrder {
  private readonly collator: Intl.Collator = new Intl.Collator(undefined, { numeric: true })

  compare(a: LibraryTitle, b: LibraryTitle, descending: boolean = false): number {
    const left = a.sortTitle || a.title
    const right = b.sortTitle || b.title
    // 数值相同时少补零的排在前面。同名作品按入架时间、ID 固定先后，避免跨书续读跳过一本。
    const order = this.collator.compare(left, right) || left.length - right.length
    if (order !== 0) return descending ? -order : order
    return a.createdAt - b.createdAt || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1)
  }
}
