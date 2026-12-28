// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import { Socket } from "phoenix"
import { LiveSocket } from "phoenix_live_view"
import topbar from "../vendor/topbar"
import QuoteMenu from "./hooks/quote_menu"
import Turnstile from "./hooks/turnstile"
import SessionLogin from "./hooks/session_login"
import InfiniteScroll from "./hooks/infinite_scroll"
import ReconsiderMotionAd from "./hooks/reconsider_motion_ad"
import ReconsiderDraft from "./hooks/reconsider_draft"
import { setupEngagement } from "./engagement.mjs"

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

import ListAutosave from "./hooks/list_autosave"
import CouncilUI from "./hooks/council_ui"
import CouncilBookmark from "./hooks/council_bookmark"

let Hooks = {
  ListAutosave: ListAutosave,
  CouncilUI: CouncilUI,
  CouncilBookmark: CouncilBookmark,
  QuoteMenu: QuoteMenu,
  Turnstile: Turnstile,
  SessionLogin: SessionLogin,
  InfiniteScroll: InfiniteScroll,
  ReconsiderDraft: ReconsiderDraft,
  ReconsiderMotionAd: ReconsiderMotionAd
};

let liveSocket = new LiveSocket("/live", Socket, {
  params: {_csrf_token: csrfToken},
  hooks: Hooks
})

// Keep initials visible underneath the photo when a profile image cannot load.
// Capture also handles images inserted later by LiveView patches.
document.addEventListener("error", (event) => {
  if (event.target instanceof HTMLImageElement && event.target.matches("[data-person-image]")) {
    event.target.classList.add("invisible")
  }
}, true)

document.addEventListener("load", (event) => {
  if (event.target instanceof HTMLImageElement && event.target.matches("[data-person-image]")) {
    event.target.classList.remove("invisible")
  }
}, true)

function restoreProfileImageFallbacks() {
  document.querySelectorAll("img[data-person-image]").forEach((image) => {
    if (image.complete && image.naturalWidth === 0) image.classList.add("invisible")
  })
}

// Cached failures may precede this script, and LiveView patches can restore
// the original class on an image that has already failed to load.
restoreProfileImageFallbacks()
document.addEventListener("phx:update", restoreProfileImageFallbacks)

// Show progress bar on live navigation and form submits
topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" })
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

setupEngagement()

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

async function writeToClipboard(text) {
  if ((navigator.clipboard && window.isSecureContext)) {
    return navigator.clipboard.writeText(text)
  }

  const textarea = document.createElement("textarea")
  textarea.value = text
  textarea.style.position = "fixed"
  textarea.style.top = "-1000px"
  textarea.style.left = "-1000px"
  document.body.appendChild(textarea)
  textarea.focus()
  textarea.select()

  try {
    document.execCommand("copy")
  } finally {
    document.body.removeChild(textarea)
  }
}

function setupCopyButtons() {
  document.addEventListener("click", async (event) => {
    const button = event.target.closest("[data-copy-target], [data-copy-current-url]")
    if (!button) return

    let text = ""

    if (button.hasAttribute("data-copy-current-url")) {
      text = button.dataset.copyUrl
        ? new URL(button.dataset.copyUrl, window.location.origin).href
        : window.location.href
    } else {
      const targetId = button.dataset.copyTarget
      if (!targetId) return

      const content = document.getElementById(targetId)
      if (!content) return

      text = content.innerText.trim()
    }

    if (!text) return

    try {
      await writeToClipboard(text)
      const originalLabel = button.getAttribute("data-original-label") || button.getAttribute("aria-label") || button.innerText.trim() || "Copy"
      button.setAttribute("data-original-label", originalLabel)

      const originalText = button.getAttribute("data-original-text") || button.innerText.trim()
      const successLabel = button.dataset.copySuccessLabel
      // Keep the accessible name in sync with the visible text (WCAG 2.5.3).
      button.setAttribute("aria-label", successLabel || "Copied!")
      if (successLabel) {
        button.setAttribute("data-original-text", originalText)
        button.textContent = successLabel
      }

      button.classList.add("text-blue-600")
      setTimeout(() => {
        button.classList.remove("text-blue-600")
        button.setAttribute("aria-label", button.getAttribute("data-original-label") || "Copy")
        if (successLabel) {
          button.textContent = button.getAttribute("data-original-text") || originalText
        }
      }, 1500)
    } catch (error) {
      console.error("Unable to copy text", error)
    }
  })
}

setupCopyButtons()


window.addEventListener("phx:clear-autocomplete", (event) => {
  const inputId = event.detail && event.detail.id
  const input = inputId && document.getElementById(inputId)

  if (input) input.value = ""
})
