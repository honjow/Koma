import { common } from '@kit.AbilityKit'
import { Comic, Page } from './ComicModels'
import { RemoteServerStore } from './RemoteServerStore'
import { SuwayomiChapter, suwayomiId, suwayomiPages } from '../remote/SuwayomiModels'

// Only resolve a page plan after the caller checked the phone's offline copy.
// The URL contains a mutable chapter index. Never persist it as the chapter ID.
/** @throws 无法取得当前页表时交给阅读重试或下载等待流程处理。 */
export async function resolveSuwayomiPages(context: common.UIAbilityContext, comic: Comic, key: string,
  onChapter?: (chapter: SuwayomiChapter) => void): Promise<Page[]> {
  const server = comic.remoteServerId ?? ''
  const client = await new RemoteServerStore(context).suwayomiClient(server)
  const plan = await client.pages(suwayomiId(key, server, 'chapter'), suwayomiId(comic.id, server, 'manga'))
  const pages = suwayomiPages(comic, key, plan)
  for (const page of pages) page.uri = client.baseUrl + '/' + page.uri
  if (onChapter) onChapter(plan.chapter)
  return pages
}
