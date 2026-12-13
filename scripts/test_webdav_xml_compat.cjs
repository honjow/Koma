const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function compile(name, modules = {}) {
  const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/remote', name + '.ets'), 'utf8')
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2020,
    module: ts.ModuleKind.CommonJS } }).outputText
  const exports = {}
  new Function('require', 'exports', js)(module => modules[module], exports)
  return exports
}

const models = compile('WebDavModels')
const errors = compile('PrivateLibraryRequest')
const webdav = compile('WebDavClient', { './WebDavModels': models, './PrivateLibraryRequest': errors })
const { WebDavClient } = webdav
const { WebDavLibraryClient } = compile('../model/WebDavLibraryClient', {
  '@kit.ArkTS': { taskpool: { execute: async (work, ...args) => structuredClone(work(...args)) } },
  '../remote/WebDavModels': models, '../remote/PrivateLibraryRequest': errors, '../remote/WebDavClient': webdav,
  '../import/ImageSortUtils': compile('../import/ImageSortUtils'), './WebDavNames': compile('../model/WebDavNames'),
})

test('WebDAV 浏览解析带点的命名空间和结束标签前的空白', async () => {
  const xml = `<?xml version="1.0" encoding="utf-8"?>
    <dav.v1:multistatus xmlns:dav.v1="DAV:">
      <dav.v1:response><dav.v1:href>/dav/漫画/</dav.v1:href >
        <dav.v1:propstat><dav.v1:prop><dav.v1:displayname>漫画</dav.v1:displayname >
          <dav.v1:resourcetype><dav.v1:collection /></dav.v1:resourcetype >
        </dav.v1:prop ><dav.v1:status>HTTP/1.1 200 OK</dav.v1:status ></dav.v1:propstat >
      </dav.v1:response >
      <dav.v1:response><dav.v1:href>/dav/漫画/01.cbz</dav.v1:href >
        <dav.v1:propstat><dav.v1:prop><dav.v1:displayname>第一话</dav.v1:displayname >
          <dav.v1:resourcetype/><dav.v1:getcontentlength>42</dav.v1:getcontentlength >
        </dav.v1:prop ><dav.v1:status>HTTP/1.1 200 OK</dav.v1:status ></dav.v1:propstat >
      </dav.v1:response >
    </dav.v1:multistatus>`
  const client = new WebDavClient({ server: { baseUrl: 'https://example.test/dav', authKind: models.WebDavAuthKind.NONE },
    http: { request: async () => ({ status: 207, body: xml }) } })
  const resources = await client.propfind()
  assert.equal(resources.length, 2)
  assert.equal(resources[0].href, 'https://example.test/dav/漫画/')
  assert.equal(resources[0].displayname, '漫画')
  assert.equal(resources[0].isCollection, true)
  assert.equal(resources[1].displayname, '第一话')
  assert.equal(resources[1].contentLength, 42)
  assert.equal(resources[1].candidateKind, models.DavComicCandidateKind.ARCHIVE)
})

test('WebDAV 207 不能把登录页或目录本身的拒绝当作空目录', async () => {
  const server = { baseUrl: 'http://127.0.0.1:25600/dav', rootPath: 'Comics', authKind: models.WebDavAuthKind.NONE }
  let body = '<html>Sign in</html>'
  const client = new WebDavLibraryClient({ server, http: { request: async () => ({ status: 207, body }) } })
  await assert.rejects(client.propfind(), { kind: 'response' })
  body = '<multistatus><response><href>/dav/Comics/</href><status>HTTP/1.1 403 Forbidden</status></response></multistatus>'
  await assert.rejects(client.propfind(), { kind: 'http', code: 403 })
  const parts = ['Alpha 路径 & 100%', 'Beta + #1']
  assert.deepEqual(client.relativeSegments(client.buildUrl(parts)), parts)
  assert.equal(client.relativeSegments('http://127.0.0.1:25600/dav/Comics2/book'), undefined)
  assert.equal(client.relativeSegments('https://other.test/dav/Comics/book'), undefined)
  assert.equal(client.relativeSegments('http://127.0.0.1:25600/dav/Comics/%2e%2e/book'), undefined)
})

test('WebDAV 只列直属条目，自然页序保留同名的不同图片，搜索仍按服务端顺序取路径', async () => {
  const server = { baseUrl: 'https://example.test/dav', rootPath: '漫画', authKind: models.WebDavAuthKind.NONE }
  const directory = '/dav/漫画/卷%201/'
  const row = (href, name = '', folder = false) =>
    '<d:response><d:href>' + href + '</d:href><d:propstat><d:prop><d:displayname>' + name +
    '</d:displayname><d:resourcetype>' + (folder ? '<d:collection/>' : '') +
    '</d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
  const body = '<d:multistatus xmlns:d="DAV:">' + row(directory, '本目录', true) +
    row(directory + '10.jpg') + row(directory + '章10/', '', true) + row(directory + '02.jpg') +
    row(directory + '章2/', '', true) + row(directory + '章2/1.jpg') + row(directory + '2.jpg') +
    row(directory + 'a.jpg', '3.jpg') + row(directory + 'b.jpg', '3.jpg') +
    row('/dav/漫画2/4.jpg') + row('https://other.test' + directory + '5.jpg') +
    row(directory + '%2e%2e/6.jpg') + row(directory + 'extra.zip') + '</d:multistatus>'
  const client = new WebDavLibraryClient({ server, http: { request: async () => ({ status: 207, body }) } })
  const { folders, images } = await client.readDirectory(['卷 1'])
  assert.deepEqual(folders.map(item => item.displayname), ['章2', '章10'])
  assert.deepEqual(images.map(item => item.href.split('/').pop()), ['2.jpg', '02.jpg', 'a.jpg', 'b.jpg', '10.jpg'])
  const matches = await client.propfind(['卷 1'])
  assert.deepEqual(matches[1].libraryPath, ['卷 1', '10.jpg'])
  assert.equal(matches.some(item => /other\.test|漫画2|%2e/i.test(item.href)), false)
})
