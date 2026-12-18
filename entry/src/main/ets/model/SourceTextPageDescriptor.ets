export interface SourceTextPage {
  template: string
  heading: string
  paragraphs: string[]
  layout?: SourceTextLayout
}

/** A source-owned page resolved through get_image_request, never an invented URL. */
export interface SourceTextPageRequest {
  template: string
}

export function sourceTextPageRequest(value: Object | undefined): SourceTextPageRequest {
  const template = (value as Record<string, Object> | undefined)?.['template']
  if (template !== 'layout_v1' && template !== 'zaimanhua-chapter-comments') {
    throw new Error('source_text_page_request_invalid')
  }
  return { template: template as string }
}

export interface SourceTextLayout {
  width: number
  paddingX: number
  paddingY: number
  fontSize: number
  headingSize: number
  gap: number
  minHeight: number
  maxHeight: number
  flow: string
  overflow: string
}

function layoutNumber(fields: Record<string, Object>, key: string, min: number, max: number): number {
  const value = fields[key]
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
    throw new Error('source_text_page_invalid')
  }
  return value
}

export function sourceTextLayout(value: Object | undefined): SourceTextLayout {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('source_text_page_invalid')
  const fields = value as Record<string, Object>
  const flow = fields['flow']
  const overflow = fields['overflow']
  if ((flow !== 'joined' && flow !== 'blocks') ||
    (overflow !== 'fail' && overflow !== 'stop' && overflow !== 'skipMultiline') ||
    (flow === 'joined' && overflow !== 'fail')) throw new Error('source_text_page_invalid')
  const width = layoutNumber(fields, 'width', 320, 1080)
  const maxHeight = layoutNumber(fields, 'maxHeight', 320, 16384)
  return {
    width, maxHeight, paddingX: layoutNumber(fields, 'paddingX', 0, Math.floor((width - 128) / 2)),
    paddingY: layoutNumber(fields, 'paddingY', 1, 128), gap: layoutNumber(fields, 'gap', 0, 128),
    fontSize: layoutNumber(fields, 'fontSize', 12, 96), headingSize: layoutNumber(fields, 'headingSize', 12, 96),
    minHeight: layoutNumber(fields, 'minHeight', 0, maxHeight), flow: flow as string, overflow: overflow as string,
  }
}

// Frozen wire compatibility for published packages and saved pages. Never select by site identity.
export function resolvedTextLayout(spec: SourceTextPage): SourceTextLayout {
  if (spec.template === 'layout_v1') return sourceTextLayout(spec.layout)
  if (spec.template === 'webtoon-author-notes') {
    return { width: 1000, paddingX: 50, paddingY: 25, fontSize: 30, headingSize: 36, gap: 0,
      minHeight: 0, maxHeight: 16384, flow: 'joined', overflow: 'fail' }
  }
  if (spec.template === 'zaimanhua-chapter-comments') {
    return { width: 1080, paddingX: 50, paddingY: 25, fontSize: 30, headingSize: 36, gap: 30,
      minHeight: 1080, maxHeight: 1920, flow: 'blocks', overflow: 'skipMultiline' }
  }
  if (spec.template === 'dm5-chapter-comments') {
    return { width: 1080, paddingX: 32, paddingY: 32, fontSize: 32, headingSize: 36, gap: 32,
      minHeight: 0, maxHeight: 1920, flow: 'blocks', overflow: 'stop' }
  }
  throw new Error('source_text_page_invalid')
}

export function resolvedTextHeading(spec: SourceTextPage): string {
  if (spec.template === 'zaimanhua-chapter-comments') return '章末吐槽：'
  return spec.template === 'dm5-chapter-comments' ? '' : spec.heading
}

/** The source owns JSON/HTML decoding. This boundary only accepts plain Unicode;
 * it never interprets markup or loads fonts, scripts, URLs or credentials.
 */
export function sourceTextPage(value: Object | undefined): SourceTextPage {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error('source_text_page_invalid')
  }
  const fields = value as Record<string, Object>
  const template = fields['template']
  const heading = fields['heading'] ?? ''
  const paragraphs = fields['paragraphs']
  if ((template !== 'layout_v1' && template !== 'webtoon-author-notes' && template !== 'dm5-chapter-comments' &&
    template !== 'zaimanhua-chapter-comments') ||
    typeof heading !== 'string' || !Array.isArray(paragraphs) || paragraphs.length > 1000) {
    throw new Error('source_text_page_invalid')
  }
  let length: number = heading.length
  const lines: string[] = []
  for (const paragraph of paragraphs as Object[]) {
    if (typeof paragraph !== 'string') throw new Error('source_text_page_invalid')
    length += paragraph.length
    if (length > 64000) throw new Error('source_text_page_too_large')
    lines.push(paragraph)
  }
  if (length === 0 || length > 64000) throw new Error('source_text_page_invalid')
  const spec: SourceTextPage = { template: template as string, heading, paragraphs: lines }
  if (template === 'layout_v1') spec.layout = sourceTextLayout(fields['layout'])
  return spec
}
