import { taskpool, util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { EPUB_CONTAINER_PATH, epubImageReferences, epubIsPageDocument, epubPackagePath, EpubResource,
  parseEpubPackage, readEpubImages, readEpubPackage } from './EpubReadingOrder'
import { isSupportedImagePath } from './ImageSortUtils'
import { nativeComicArchive } from './NativeArchiveExtraction'
import { comicArchiveExtractionRoot } from './ComicArchiveBookmarks'
import { Comic } from '../model/ComicModels'

const EPUB_XML_LIMIT: number = 4 * 1024 * 1024
const EPUB_COVER_LIMIT: number = 32 * 1024 * 1024
const EPUB_COVER_PROBE_EDGE: number = 128

export interface EpubCover {
  path: string
  bytes: ArrayBuffer
}

/** @throws EPUB 阅读顺序读取失败时向工作任务调用方传播。 */
@Concurrent
function parseEpubOnWorker(root: string): string[] { return readEpubImages(root) }

/** @throws EPUB 阅读顺序解析任务失败时向导入或阅读入口传播。 */
export async function readOrderedEpubImages(extractionDir: string): Promise<string[]> {
  return await taskpool.execute(new taskpool.Task(parseEpubOnWorker, extractionDir)) as string[]
}

function coverUri(path: string): string {
  return 'file://' + path.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')
}

function isCoverDocument(resource: EpubResource): boolean {
  return epubIsPageDocument(resource) || /\.(?:xhtml|html|htm|svg)$/i.test(resource.path)
}

async function coverImages(resource: EpubResource, readText: (path: string) => Promise<string>): Promise<string[]> {
  if (!isCoverDocument(resource)) {
    return resource.mediaType.startsWith('image/') || isSupportedImagePath(resource.path) ? [resource.path] : []
  }
  const images: string[] = resource.mediaType === 'image/svg+xml' || /\.svg$/i.test(resource.path) ? [resource.path] : []
  try {
    return images.concat(epubImageReferences(await readText(resource.path), resource.path, false))
  } catch (_error) {
    return images
  }
}

async function checkCoverImage(source: image.ImageSource): Promise<void> {
  try {
    const size = (await source.getImageInfo()).size
    if (size.width < 1 || size.height < 1) throw new Error('Invalid EPUB cover image size')
    const scale = Math.min(1, EPUB_COVER_PROBE_EDGE / Math.max(size.width, size.height))
    const pixels = await source.createPixelMap({
      desiredSize: { width: Math.max(1, Math.round(size.width * scale)),
        height: Math.max(1, Math.round(size.height * scale)) },
    })
    await pixels.release()
  } finally {
    await source.release()
  }
}

/** @throws 封面清单解析失败时由调用方尝试回退。 */
@Concurrent
function parseExtractedEpubCovers(root: string): EpubResource[] { return readEpubPackage(root, false).covers }

/** An explicit cover may be outside the spine. It never becomes an extra reading page. */
export async function findExtractedEpubCover(root: string, fallbackPaths: string[] = []): Promise<string | undefined> {
  const declared = await taskpool.execute(new taskpool.Task(parseExtractedEpubCovers, root))
    .catch((): EpubResource[] => []) as EpubResource[]
  const visited = new Set<string>()
  const readText = (path: string): Promise<string> => fs.readText(`${root}/${path}`)
  for (const resource of declared.concat(fallbackPaths.map((path: string): EpubResource => ({ path, mediaType: '' })))) {
    for (const path of await coverImages(resource, readText)) {
      if (visited.has(path)) continue
      visited.add(path)
      try {
        const absolute = `${root}/${path}`
        await checkCoverImage(image.createImageSource(absolute))
        return coverUri(absolute)
      } catch (_error) {
        // Bad/missing cover: keep trying the remaining declarations and body images.
      }
    }
  }
  return undefined
}

/** @throws EPUB 包读取或解析失败时向封面查找流程传播。 */
async function zipEpubCover(archive: number): Promise<EpubCover | undefined> {
  const readText = async (path: string): Promise<string> => {
    const bytes = await nativeComicArchive.readZipEntry(archive, path, EPUB_XML_LIMIT)
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes))
  }
  const container = await readText(EPUB_CONTAINER_PATH).catch((): undefined => undefined)
  const packagePath = epubPackagePath(container)
  const xml = await readText(packagePath)
  const declared = parseEpubPackage(xml, packagePath, false).covers
  const visited = new Set<string>()
  const pick = async (resources: EpubResource[]): Promise<EpubCover | undefined> => {
    for (const resource of resources) {
      for (const path of await coverImages(resource, readText)) {
        if (visited.has(path)) continue
        visited.add(path)
        try {
          const bytes = await nativeComicArchive.readZipEntry(archive, path, EPUB_COVER_LIMIT)
          await checkCoverImage(image.createImageSource(bytes))
          return { path, bytes }
        } catch (_error) {
          // The optional cover must not prevent importing the folder.
        }
      }
    }
    return undefined
  }
  const cover = await pick(declared)
  if (cover !== undefined) return cover
  return pick(parseEpubPackage(xml, packagePath).readingOrder)
}

/** Read just the optional cover entry; folder chapter pages remain deferred.
 * @throws 归档打开、封面解析或关闭失败时向调用流程传播。 */
export async function readFolderEpubCover(sourceUri: string): Promise<EpubCover | undefined> {
  const archive = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
  try {
    return await zipEpubCover(archive.fd)
  } finally {
    await fs.close(archive)
  }
}

/** Repair one standalone EPUB using its retained assets.
 * @throws 保留资源读取或封面查找失败时向详情页修复流程传播。 */
export async function repairLocalEpubCover(comic: Comic): Promise<string | undefined> {
  const storedCover = comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri
  const firstPage = comic.chapters[0]?.pages[0]?.uri
  const root = firstPage === undefined ? undefined : comicArchiveExtractionRoot(firstPage)
  if (root === undefined) return undefined
  if (storedCover !== undefined && storedCover !== firstPage &&
    !comic.chapters[0]?.pages.some((page): boolean => page.uri === storedCover)) {
    const existing = storedCover.startsWith('file://') ? decodeURIComponent(storedCover.substring(7)) : ''
    if (existing && await fs.access(existing).catch((): boolean => false)) return undefined
  }
  const declared = await findExtractedEpubCover(root)
  if (declared !== undefined) return declared
  if (storedCover !== undefined && storedCover.startsWith('file://') &&
    await fs.access(decodeURIComponent(storedCover.substring(7))).catch((): boolean => false)) return undefined
  return findExtractedEpubCover(root, await readOrderedEpubImages(root))
}
