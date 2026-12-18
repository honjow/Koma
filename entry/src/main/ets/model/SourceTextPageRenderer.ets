import { taskpool } from '@kit.ArkTS'
import { drawing, text } from '@kit.ArkGraphics2D'
import { image } from '@kit.ImageKit'
import { sourceTextParagraph } from './SourceTextPageLayout'

import { SourceTextPage, resolvedTextLayout, resolvedTextHeading } from './SourceTextPageDescriptor'

/** @throws 文本页绘制或编码失败时向任务调用者传播。 */
@Concurrent
export async function renderSourceTextPageWorker(spec: SourceTextPage): Promise<ArrayBuffer> {
  const style = resolvedTextLayout(spec)
  const heading = resolvedTextHeading(spec)
  const joined = style.flow === 'joined'
  const width = style.width
  const x = style.paddingX
  const padding = style.paddingY
  const layouts: text.Paragraph[] = []
  let height: number = padding
  if (heading.length > 0) {
    const title = sourceTextParagraph(heading, width - 2 * x, style.headingSize, true, joined)
    layouts.push(title)
    height += Math.ceil(title.getHeight())
    if (height > style.maxHeight && spec.layout !== undefined) throw new Error('source_text_page_too_tall')
  }
  const blocks = joined ? [spec.paragraphs.join('\n')] : spec.paragraphs
  for (const block of blocks) {
    if (joined && block.length === 0) continue
    const layout = sourceTextParagraph(block, width - 2 * x, style.fontSize, false, joined)
    const next = height + Math.ceil(layout.getHeight()) + style.gap
    if (next > style.maxHeight) {
      if (style.overflow === 'fail') throw new Error('source_text_page_too_tall')
      if (style.overflow === 'skipMultiline' && layout.getLineCount() > 1) continue
      break
    }
    layouts.push(layout)
    height = next
  }
  // Blocks already reserve a trailing gap. A title adds the bottom inset
  // instead of consuming body space from the whole-paragraph cutoff.
  if (joined || heading.length > 0) height += padding
  if (height > style.maxHeight && style.overflow === 'fail') throw new Error('source_text_page_too_tall')
  height = Math.min(style.maxHeight, Math.max(style.minHeight, height))
  const pixelMap = await image.createPixelMap(new ArrayBuffer(width * height * 4), {
    size: { width, height }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true,
    alphaType: image.AlphaType.OPAQUE,
  })
  let packer: image.ImagePacker | undefined
  try {
    packer = image.createImagePacker()
    const canvas = new drawing.Canvas(pixelMap)
    canvas.drawColor(255, 255, 255, 255)
    let y: number = padding
    for (const layout of layouts) {
      layout.paint(canvas, x, y)
      y += Math.ceil(layout.getHeight()) + style.gap
    }
    return await packer.packToData(pixelMap, { format: 'image/png', quality: 100 })
  } finally {
    // Pixel ownership starts before packer creation and must survive its failure.
    try { if (packer !== undefined) await packer.release() } finally { await pixelMap.release() }
  }
}

/** @throws 绘制任务失败时向页面加载流程传播，不发布不完整的文字页。 */
export function renderSourceTextPage(spec: SourceTextPage): Promise<ArrayBuffer> {
  return taskpool.execute(renderSourceTextPageWorker, spec) as Promise<ArrayBuffer>
}
