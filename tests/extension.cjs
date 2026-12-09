const fs = require('node:fs')
const vm = require('node:vm')
const assert = require('node:assert/strict')
const iconContext = {}
vm.runInNewContext(fs.readFileSync('Extension/icon.js','utf8'), iconContext)
assert.equal(iconContext.downloadVideoMark, fs.readFileSync('Resources/DownloadVideo.svg','utf8').trim()
  .replace('width="1024" height="1024"','width="20" height="20" aria-hidden="true" focusable="false"'))
const manifest = JSON.parse(fs.readFileSync('Extension/manifest.json'))
assert.deepEqual(manifest.icons, manifest.action.default_icon)
for (const [size, file] of Object.entries(manifest.icons)) {
  const png = fs.readFileSync('Extension/' + file)
  assert.equal(png.readUInt32BE(16), Number(size))
  assert.equal(png.readUInt32BE(20), Number(size))
}
for (const entry of manifest.content_scripts) assert.equal(entry.js[0], 'icon.js')
let installed, menu, click, handle, last
const chrome = {
  contextMenus: {removeAll: cb=>cb(),create: item=>menu=item,onClicked:{addListener: cb=>click=cb}},
  action: {onClicked:{addListener:()=>{}}},
  runtime: {
    id:'test',onInstalled:{addListener: cb=>installed=cb},onMessage:{addListener: cb=>handle=cb},
    sendNativeMessage: (_,data,cb)=>{last=data.url; cb({ok:true})}
  }
}
const context={chrome,URL,setTimeout,clearTimeout}
vm.runInNewContext(fs.readFileSync('Extension/worker.js','utf8'),context)
installed()
assert.ok(['link','video','selection','page','frame'].every(x=>menu.contexts.includes(x)))
const daily='https://www.dailymotion.com/video/x84sh87'
const vimeo='https://vimeo.com/123456'
const youtube='https://www.youtube.com/watch?v=abcDe1234-_'
const cases=[
  [{pageUrl:vimeo,linkUrl:daily},daily],
  [{selectionText:'Le lien '+daily+' !',pageUrl:vimeo},daily],
  [{selectionText:'www.dailymotion.com/video/x84sh87'},daily],
  [{selectionText:daily+' '+vimeo},null],
  [{selectionText:'sans URL',pageUrl:daily},null],
  [{srcUrl:'blob:'+daily,frameUrl:vimeo,pageUrl:daily},vimeo],
  [{srcUrl:'https://example.org/file.mp4?token=abc%2F12&x=3',pageUrl:daily},'https://example.org/file.mp4?token=abc%2F12&x=3'],
  [{linkUrl:'https://youtu.be/abcDe1234-_?t=10'},youtube],
  [{pageUrl:'https://www.youtube.com/shorts/abcDe1234-_'},youtube],
  [{pageUrl:'file:///etc/hosts'},null],
  [{linkUrl:'javascript:void(0)',pageUrl:daily},null],
  [{linkUrl:'https://user:pass@example.com/'},null],
  [{linkUrl:'https://example.com/'+ 'x'.repeat(8192)},null]
]
;(async()=>{
  for (const [info,expected] of cases) {
    last=null
    await click({...info,menuItemId:menu.id},{})
    assert.equal(last,expected)
  }
  const sender={tab:{id:5},id:'test',origin:'https://www.dailymotion.com',frameId:0}
  assert.equal(handle({url:vimeo},sender,()=>{}),undefined)
  assert.equal(handle({url:daily},sender,()=>{}),true)
  assert.equal(last,daily)
  console.log('Menu contextuel, sélections, URL, origine des lecteurs et doublons YouTube vérifiés.')
})().catch(err=>{console.error(err);process.exitCode=1})
