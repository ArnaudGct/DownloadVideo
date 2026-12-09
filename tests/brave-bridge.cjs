// Opt-in integration test on macOS. Run after npm run build with playwright-core available.
// Test the actual native channel, using a distinct host and a paused queue.
const { chromium } = require('playwright-core')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { execFileSync } = require('node:child_process')
const assert = require('node:assert/strict')
const support = path.join(os.homedir(), 'Library/Application Support')
const name = 'fr.arnaudgct.downloadvideo'
const manifest = path.join(support, 'Google/Chrome/NativeMessagingHosts', name + '.json')
const actual = JSON.parse(fs.readFileSync(manifest))
const temp = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()), 'dv-bridge-'))
const testName = name + '.test' + process.pid
const testManifest = path.join(path.dirname(manifest), testName + '.json')
const profile = path.join(support, testName)
const file = path.join(profile, 'workspace.json')
const app = path.join(temp, 'DownloadVideo.app')
const ext = path.join(temp, 'Extension')
const workerPath = path.join(ext, 'worker.js')
let registered = false, created = false
async function test() {
  execFileSync('ditto', ['Essai/DownloadVideo.app', app])
  execFileSync('plutil', ['-replace', 'CFBundleIdentifier', '-string', testName, app + '/Contents/Info.plist'])
  // Keep the real app and native host, but stop before yt-dlp accesses any website.
  const engine = app + '/Contents/Helpers/downloadvideo-engine'
  fs.unlinkSync(engine)
  fs.copyFileSync('/usr/bin/false', engine)
  execFileSync('codesign', ['--force', '--sign', '-', app])
  fs.mkdirSync(profile)
  created = true
  const draft = { text:'Brouillon de test', rows:{} }
  const options = {mode:'edit', quality:'best', container:'mp4', audio:'wav'}
  fs.writeFileSync(file, JSON.stringify({preferences:{directory:temp,keep:true,options},
    history:[], draft, youtubePause:{reason:'verification'}}))
  fs.cpSync('Extension', ext, {recursive:true})
  fs.writeFileSync(workerPath, fs.readFileSync(workerPath,'utf8').replace(name, testName))
  fs.writeFileSync(testManifest, JSON.stringify({...actual, name:testName,
    path:app + '/Contents/Helpers/downloadvideo-browser'}), {flag:'wx'})
  registered = true
  const ctx = await chromium.launchPersistentContext('', {
    headless:true, executablePath:'/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
    args:['--disable-extensions-except='+ext, '--load-extension='+ext, '--disable-background-networking',
      '--no-default-browser-check', '--disable-component-update']
  })
  try {
    const worker = ctx.serviceWorkers().find(w=>w.url().endsWith('/worker.js')) ||
      await ctx.waitForEvent('serviceworker',{predicate:w=>w.url().endsWith('/worker.js'),timeout:6000})
    assert.ok(actual.allowed_origins.includes(worker.url().replace('worker.js','')))
    // Invalid IDs must reach the production helper but never start a download.
    const rejected = await worker.evaluate(host=>new Promise((resolve,reject)=>
      chrome.runtime.sendNativeMessage(host,{id:'invalid'},r=>chrome.runtime.lastError ?
        reject(Error(chrome.runtime.lastError.message)) : resolve(r))), name)
    assert.deepEqual(rejected, {ok:false})
    console.log('Relais installé accessible depuis Brave.')
    const page = await ctx.newPage()
    await page.route('**/*',route=>route.fulfill({contentType:'text/html',body:
      '<ytd-watch-metadata><div id="actions"><div id="top-level-buttons-computed"><segmented-like-dislike-button-view-model>Votes</segmented-like-dislike-button-view-model><button>Partager</button></div></div></ytd-watch-metadata>'}))
    const url = 'https://www.youtube.com/watch?v=abcDe1234-_'
    await page.goto(url)
    await page.locator('#downloadvideo-mac svg rect[fill="#3933cf"]').waitFor({timeout:5000})
    await page.locator('#downloadvideo-mac').click({timeout:5000})
    await page.getByText('Ajouté à la file',{exact:true}).waitFor({timeout:13000})
    const saved = JSON.parse(fs.readFileSync(file))
    assert.deepEqual(saved.draft, draft)
    assert.equal(saved.history.length,1)
    assert.equal(saved.history[0].url,url)
    assert.equal(saved.history[0].state,'waiting')
    assert.deepEqual(saved.pendingIDs,[saved.history[0].id])
    console.log('Clic → relais natif → lancement de l’app → ajout confirmé. Brouillon intact.')
    await page.unroute('**/*')
    await page.route('**/*', route=>route.fulfill({contentType:'text/html',
      body:'<video style="width:640px;height:360px;background:#333"></video>'}))
    for (const address of ['https://www.dailymotion.com/video/x84sh87',
      'https://player.vimeo.com/video/123456', 'https://www.tiktok.com/@demo/video/1234567890123456789']) {
      await page.goto(address)
      const player = page.locator('#downloadvideo-player')
      await player.waitFor({timeout:4000})
      const rect = await player.boundingBox()
      await page.mouse.click(rect.x+25,rect.y+14)
      for (let attempt=0;attempt<50;attempt++) {
        if (JSON.parse(fs.readFileSync(file)).history[0]?.url === address) break
        await new Promise(resolve=>setTimeout(resolve,100))
      }
      const entry = JSON.parse(fs.readFileSync(file)).history[0]
      assert.equal(entry.url,address)
      console.log('Adresse transmise',address,entry.state)
    }
    await page.goto('https://www.dailymotion.com/video/x84sh87')
    await page.locator('#downloadvideo-player').waitFor({timeout:4000})
    await page.locator('video').evaluate(video=>video.remove())
    await page.locator('#downloadvideo-player').waitFor({state:'hidden',timeout:3000})
    console.log('Le bouton disparaît avec le lecteur.')
  } finally { await ctx.close() }
}
test().catch(error=>{console.error(error);process.exitCode=1}).finally(()=>{
  if (registered) fs.unlinkSync(testManifest)
  try {
    const lines = execFileSync('/bin/ps',['-axo','pid=,comm='],{encoding:'utf8'}).split('\n')
    for (const line of lines) if (line.trim().endsWith(' '+app+'/Contents/MacOS/DownloadVideo'))
      process.kill(parseInt(line,10),'SIGTERM')
  } finally {
    if (created) fs.rmSync(profile,{recursive:true})
    fs.rmSync(temp,{recursive:true})
  }
})
