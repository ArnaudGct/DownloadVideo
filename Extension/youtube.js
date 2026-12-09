(() => {
  const button = document.createElement('button')
  button.type = 'button'
  button.id = 'downloadvideo-mac'
  button.title = 'Télécharger avec DownloadVideo'
  button.style.cssText = `display:inline-flex;align-items:center;gap:6px;flex-shrink:0;
    height:36px;border:0;border-radius:18px;padding:0 14px;margin-left:8px;
    background:var(--yt-spec-badge-chip-background,rgba(128,128,128,.2));
    color:var(--yt-spec-text-primary,inherit);cursor:pointer;font:500 14px Roboto,Arial,sans-serif`
  button.innerHTML = globalThis.downloadVideoMark + '<span>Télécharger</span>'
  const label = button.lastElementChild
  let current, timer, scheduled = false
  function video() {
    const id = new URL(location.href).searchParams.get('v')
    return location.pathname === '/watch' && /^[\w-]{11}$/.test(id || '') ? id : null
  }
  function reset() {
    button.disabled = false
    label.textContent = 'Télécharger'
    button.title = 'Télécharger avec DownloadVideo'
  }
  function attach() {
    scheduled = false
    const id = video()
    if (current !== id) {
      current = id
      clearTimeout(timer)
      reset()
    }
    const bar = id && document.querySelector('ytd-watch-metadata #actions #top-level-buttons-computed, #above-the-fold #actions #top-level-buttons-computed')
    if (!bar) { button.remove(); return }
    const votes = bar.querySelector(':scope > segmented-like-dislike-button-view-model, :scope > ytd-segmented-like-dislike-button-renderer, :scope > yt-smartimation')
    if (votes && votes.nextElementSibling !== button) votes.after(button)
    else if (!votes && button.parentNode !== bar) bar.append(button)
  }
  button.addEventListener('click', async event => {
    event.stopPropagation()
    const id = video()
    if (!event.isTrusted || !id || current !== id || button.disabled) return
    button.disabled = true
    label.textContent = 'Envoi…'
    let ok = false
    try { ok = (await chrome.runtime.sendMessage({id}))?.ok } catch {}
    if (current !== id) return
    label.textContent = ok ? 'Ajouté à la file' : 'Réessayer'
    if (!ok) button.title = 'Ouvre Réglages → Général dans DownloadVideo et active le lien avec le navigateur.'
    timer = setTimeout(reset, ok ? 3000 : 5000)
  })
  document.addEventListener('yt-navigate-finish', attach)
  new MutationObserver(() => {
    if (!scheduled) { scheduled = true; requestAnimationFrame(attach) }
  }).observe(document.documentElement, {childList:true, subtree:true})
  attach()
})()
