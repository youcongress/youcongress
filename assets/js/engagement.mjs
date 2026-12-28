// The same names are used by the dashboard setup in scripts/engaged_visits.mjs.
export const goals = {
  reading: "Active 10s",
  source: "Source opened",
  dataset: "Dataset download",
  vote: "Vote saved",
  delegation: "Delegation saved",
  reconsider: "Reconsider submitted"
}

// Limit the timer to reading and participation pages. In particular, waiting
// for a sign-in code or editing account settings should not qualify a visit.
function isContentPage(path) {
  return ["/", "/explore", "/dataset", "/council", "/reconsider", "/sim",
    "/verifications", "/landing", "/moloch", "/theory-of-change"].includes(path) ||
    /^\/(a\/\d+|c\/\d+|x\/[^/]+|h\/[^/]+|groups\/[^/]+)$/.test(path) ||
    /^\/p\/(?!new$)[^/]+$/.test(path) ||
    /^\/@[^/]+(\/r\/[^/]+)?$/.test(path)
}

function trackReadingTime() {
  let path
  let remaining
  let started
  let timer

  function pause() {
    if (timer === undefined) return
    clearTimeout(timer)
    timer = undefined
    remaining -= performance.now() - started
    if (remaining <= 0) window.plausible(goals.reading)
  }

  function update() {
    pause()
    if (path !== location.pathname) {
      path = location.pathname
      remaining = isContentPage(path) ? 10000 : 0
    }
    if (remaining > 0 && document.visibilityState === "visible" && document.hasFocus()) {
      started = performance.now()
      timer = setTimeout(update, remaining)
    }
  }

  document.addEventListener("visibilitychange", update)
  window.addEventListener("focus", update)
  window.addEventListener("blur", pause)
  window.addEventListener("pagehide", pause)
  window.addEventListener("pageshow", event => {
    if (event.persisted) path = undefined
    update()
  })
  window.addEventListener("phx:navigate", update)
  update()
}

function trackLink(event) {
  if (event.type === "auxclick" && event.button !== 1) return
  const control = event.target.closest?.("[data-engagement]")
  if (!control || (event.type === "auxclick" && control.tagName !== "A")) return
  if (control.dataset.engagement === "source") window.plausible(goals.source)
  if (control.dataset.engagement === "dataset") window.plausible(goals.dataset)
}

export function setupEngagement() {
  // Both the app and the production-only Plausible script are deferred.
  document.addEventListener("DOMContentLoaded", () => {
    if (document.querySelector('#reconsider-page[data-draft-owner="guest"]')) return
    if (typeof window.plausible !== "function") return

    trackReadingTime()
    document.addEventListener("click", trackLink)
    document.addEventListener("auxclick", trackLink)
    window.addEventListener("phx:vote-saved", () => window.plausible(goals.vote))
    window.addEventListener("phx:delegation-saved", () => window.plausible(goals.delegation))
    window.addEventListener("phx:reconsider-submitted", () => window.plausible(goals.reconsider))
  })
}
