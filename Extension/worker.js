const host = 'fr.arnaudgct.downloadvideo'
const menu = 'downloadvideo-video'
const actionTitle = 'Télécharger la vidéo avec DownloadVideo'

function source(value) {
  if (typeof value !== 'string' || value.length > 8192 || !/^https?:\/\//i.test(value) ||
      /[\s\\\x00-\x1f]/.test(value)) return null
  let url
  try { url = new URL(value) } catch { return null }
  if (!url.hostname || url.username || url.password) return null
  if (/^(?:(?:www|m|music)\.)?youtube\.com$|^(?:www\.)?youtube-nocookie\.com$|^youtu\.be$/.test(url.hostname)) {
    const id = url.hostname === 'youtu.be' ? url.pathname.slice(1) :
      url.pathname === '/watch' ? url.searchParams.get('v') :
      url.pathname.match(/^\/(?:shorts|embed|live)\/([\w-]{11})(?:\/|$)/)?.[1]
    if (/^[\w-]{11}$/.test(id || '')) return 'https://www.youtube.com/watch?v=' + id
  }
  return url.href.length <= 8192 ? url.href : null
}

function target(info) {
  if (info.selectionText) {
    const selected = info.selectionText.trim()
    const address = selected.match(/https?:\/\/[^\s<>"«»]+/ig)
    if (address?.length === 1) return source(address[0].replace(/[.,;!…]+$/, ''))
    if (/^(?:[\w-]+\.)+[a-z]{2,}\/\S+$/i.test(selected)) return source('https://' + selected)
    return null
  }
  if (info.linkUrl) return source(info.linkUrl)
  return source(info.srcUrl) || source(info.frameUrl) || source(info.pageUrl)
}

function send(url) {
  if (!url) return Promise.resolve({ok:false, reason:'Sélectionne une seule adresse HTTP ou HTTPS.'})
  return new Promise(resolve => {
    chrome.runtime.sendNativeMessage(host, {url}, reply => {
      const error = chrome.runtime.lastError
      resolve(!error && reply?.ok ? {ok:true} : {ok:false, reason:error ?
        'Vérifie le relais dans les réglages de DownloadVideo.' : 'DownloadVideo n’a pas confirmé l’ajout.'})
    })
  })
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => chrome.contextMenus.create({
    id:menu, title:actionTitle, contexts:['link','selection','video','page','frame'],
    documentUrlPatterns:['http://*/*','https://*/*']
  }))
})
const badges = new Map()
async function show(tabId, result) {
  if (tabId == null) return
  clearTimeout(badges.get(tabId))
  try {
    await chrome.action.setBadgeBackgroundColor({tabId, color:result.ok ? '#3933cf' : '#a83225'})
    await chrome.action.setBadgeText({tabId, text:result.ok ? '✓' : '!'})
    await chrome.action.setTitle({tabId, title:result.ok ? 'Ajouté à la file' : result.reason})
    badges.set(tabId, setTimeout(() => {
      badges.delete(tabId)
      chrome.action.setBadgeText({tabId,text:''}).catch(()=>{})
      chrome.action.setTitle({tabId,title:actionTitle}).catch(()=>{})
    }, 5000))
  } catch {} // The source tab may already have closed.
}
chrome.contextMenus.onClicked.addListener(async (info,tab) => {
  if (info.menuItemId === menu) await show(tab?.id, await send(target(info)))
})
chrome.action.onClicked.addListener(async tab => show(tab.id, await send(source(tab.url))))
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id !== chrome.runtime.id || !sender.tab || !sender.origin) return
  if (sender.origin === 'https://www.youtube.com' && sender.frameId === 0 &&
      typeof message?.id === 'string' && /^[\w-]{11}$/.test(message.id)) {
    send('https://www.youtube.com/watch?v='+message.id).then(respond)
    return true
  }
  // Accept only the frame's own page or a same-origin video permalink.
  const url = source(message?.url)
  if (!url || new URL(message.url).origin !== sender.origin) return
  send(url).then(respond)
  return true
})
