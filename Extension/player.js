(() => {
  // Keep the YouTube watch-page control in its own action bar. Other players
  // get one floating control, attached to the video under the pointer.
  const youtube = /(^|\.)youtube(-nocookie)?\.com$/.test(location.hostname)
  const daily = /(^|\.)dailymotion\.com$/.test(location.hostname)
  if (daily && window.top !== window && Array.from(location.ancestorOrigins || [])
    .some(origin => /(^|\.)dailymotion\.com$/.test(origin.split('/')[2] || ''))) return

  const host = document.createElement('div')
  host.id = 'downloadvideo-player'
  host.style.cssText = 'all:initial!important;position:fixed!important;z-index:2147483646!important;display:none!important'
  const root = host.attachShadow({mode:'closed'})
  root.innerHTML = `<style>
    button{display:flex;align-items:center;gap:6px;cursor:pointer;background:rgba(22,22,28,.9);
      color:#fff;border:1px solid #ffffff47;box-shadow:0 2px 6px #0002;border-radius:20px;
      padding:0 12px;height:34px;font:500 13px -apple-system,BlinkMacSystemFont,Arial,sans-serif}
    button:hover,button:focus-visible{background:#3933cf}
    button:disabled{cursor:default}
    button:focus-visible{outline:2px solid white;outline-offset:2px}
    svg{width:20px;height:20px;flex:none}
  </style><button type="button" title="Télécharger avec DownloadVideo">
    ${globalThis.downloadVideoMark}<span>Télécharger</span></button>`
  const button = root.querySelector('button')
  const label = root.querySelector('span')
  let current, hovered, scheduled = false, timer, generation = 0

  function target(video) {
    // When the feed exposes a permalink, send the item rather than the feed.
    const article = video.closest('article,[data-e2e="recommend-list-item-container"],[role="article"]')
    const link = video.closest('a[href]') || article?.querySelector(
      'a[href*="/status/"] time, a[href*="/video/"], a[href*="/reel/"], a[href*="/p/"], a[href*="/videos/"]')
    const href = link?.closest('a')?.href
    if (href && new URL(href).origin === location.origin) return href
    return location.href
  }
  function candidates() {
    if (location.hostname === 'www.youtube.com' && location.pathname === '/watch' && window === top) return []
    if (youtube && !/^\/(shorts|embed|live|watch)\b/.test(location.pathname)) return []
    const selector = daily
      ? 'video, iframe[src*="dailymotion.com/"], #player-wrapper, #watching-player-placeholder'
      : 'video'
    return document.querySelectorAll(selector)
  }
  const resize = new ResizeObserver(schedule)
  const observed = new Set()
  function reset() {
    generation++
    clearTimeout(timer)
    button.disabled = false
    label.textContent = 'Télécharger'
    button.title = 'Télécharger avec DownloadVideo'
  }
  function sync() {
    scheduled = false
    let best, score = 0
    if (!document.fullscreenElement && document.visibilityState !== 'hidden') {
      const players = new Set(candidates())
      for (const old of observed) {
        if (!players.has(old)) { resize.unobserve(old); observed.delete(old) }
      }
      for (const video of players) {
        if (!observed.has(video)) { observed.add(video); resize.observe(video) }
        const r = video.getBoundingClientRect()
        const left = Math.max(0, r.left), top = Math.max(0, r.top)
        const right = Math.min(innerWidth, r.right), bottom = Math.min(innerHeight, r.bottom)
        if (right-left < 210 || bottom-top < 116 || !video.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue
        const weight = video === hovered ? Infinity : (right-left)*(bottom-top)*(video.paused === false ? 2 : 1)
        if (weight > score) { best = {video, right, top, left, bottom}; score = weight }
      }
    }
    if (!best) {
      host.style.setProperty('display','none','important')
      return
    }
    const url = target(best.video)
    if (current !== url) { current = url; reset() }
    if (!host.isConnected) document.documentElement.append(host)
    host.style.setProperty('display','block','important')
    host.style.setProperty('right',Math.round(innerWidth-best.right+12)+'px','important')
    host.style.setProperty('top',Math.round(best.top+12)+'px','important')
  }
  function schedule() {
    if (!scheduled) { scheduled = true; requestAnimationFrame(sync) }
  }
  button.addEventListener('click', async event => {
    event.stopPropagation()
    if (!event.isTrusted || button.disabled) return
    const clicked = current
    sync()
    if (clicked !== current || host.style.display === 'none') return
    const request = ++generation
    button.disabled = true
    label.textContent = 'Envoi…'
    let result
    try { result = await chrome.runtime.sendMessage({url:clicked}) } catch {}
    if (generation !== request) return
    label.textContent = result?.ok ? 'Ajouté à la file' : 'Réessayer'
    if (!result?.ok) button.title = result?.reason || 'Recharge la page pour réactiver DownloadVideo.'
    timer = setTimeout(reset, 3200)
  })
  document.addEventListener('pointerover', e => {
    if (e.target === host) return
    const video = e.target.closest?.('video') || e.target.closest?.('article,[role="article"]')?.querySelector('video')
    if (hovered !== video) { hovered = video; schedule() }
  }, true)
  for (const event of ['scroll','resize','loadedmetadata','play','pause','fullscreenchange',
    'visibilitychange','yt-navigate-finish','popstate','pageshow']) addEventListener(event,schedule,true)
  new MutationObserver(records => {
    if (records.some(r => r.target !== host && (r.type === 'attributes' ||
      [...r.addedNodes,...r.removedNodes].some(n => n.nodeType === 1 &&
        (n.matches('video,iframe,#player-wrapper,#watching-player-placeholder') || n.querySelector('video,iframe,#player-wrapper,#watching-player-placeholder')))))) schedule()
  }).observe(document.documentElement,{childList:true,subtree:true,attributes:true,attributeFilter:['src']})
  schedule()
})()
