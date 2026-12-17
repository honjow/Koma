// Exercise the standalone WASM with Koma's request envelope. No network or device needed.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const manifest = JSON.parse(readFileSync(new URL('./manifest.json', import.meta.url)))
const { instance } = await WebAssembly.instantiate(readFileSync(
  new URL('./target/wasm32-unknown-unknown/release/koma_offline_example.wasm', import.meta.url)))
const wasm = instance.exports
// Reserve one extra page for this small host's inputs, outside the module's data segment.
const input = wasm.memory.grow(1) * 65536
function write(value) {
  const bytes = Buffer.from(JSON.stringify(value))
  assert.ok(bytes.length <= 65536)
  new Uint8Array(wasm.memory.buffer, input, bytes.length).set(bytes)
  return bytes.length
}
assert.equal(wasm.koma_source_init(input, write(manifest)), 0)
function call(operation, args = {}, hostFeatures = []) {
  const len = write({type: 'request', version: 1, requestId: operation,
    operation, sourceId: manifest.id, args, settings: {}, hostFeatures})
  const ptr = operation === 'source_info' ? wasm.koma_source_info() :
    wasm['koma_source_' + operation](input, len)
  const view = new DataView(wasm.memory.buffer, ptr)
  assert.equal(view.getUint32(0, true), 0x4B4F4D41)
  const body = Buffer.from(wasm.memory.buffer, ptr + 16, view.getUint32(8, true))
  const response = JSON.parse(body.toString('utf8'))
  assert.equal(response.operation, operation)
  assert.equal(view.getUint32(4, true), Number(response.ok))
  wasm.koma_source_free(ptr)
  return response
}
assert.equal(call('source_info').data.sourceInfo.id, manifest.id)
const listingId = call('get_listings').data.listings[0].id
const mangaId = call('get_manga_list', {listingId}).data.items[0].id
assert.equal(call('search', {query: '灯塔'}).data.items[0].id, mangaId)
assert.deepEqual(call('search', {query: '无匹配'}).data.items, [])
const work = call('get_manga', {mangaId}).data.manga
const legacy = call('get_chapters', {mangaId}).data.items
const chapters = call('get_chapters', {mangaId}, ['chapter_reading_order_v1']).data.items
assert.deepEqual(legacy, chapters.map(({readingOrder, readingGroup, continuationEligible, ...base}) => base))
assert.deepEqual(chapters.map(c => c.readingOrder), [0, 1])
for (const chapter of chapters) {
  const args = {mangaId, chapterId: chapter.id}
  assert.equal(call('get_pages', args).error.code, 'host_feature_required')
  const pages = call('get_pages', args, ['text_page_image_v1']).data.pages
  assert.equal(pages.length, chapter.pageCount)
  assert.equal(pages[0].image.text.heading, chapter.title)
  assert.ok(pages[0].image.text.paragraphs[0].trim())
  console.log(work.title, chapter.title, pages[0].image.text.paragraphs[0])
}
