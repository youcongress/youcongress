const answerSelector = '#reconsider-form input[type="radio"]'
const commentSelector = '#reconsider-form textarea[data-reconsider-comment]'
const maxAge = 24 * 60 * 60 * 1000

// Drafts stay in this tab, including across authentication redirects. Never
// push them to LiveView before the existing account consent flow completes.
export default {
  mounted() {
    this.key = this.el.dataset.draftKey
    this.owner = this.el.dataset.draftOwner
    this.counted = new Set()
    this.saveObserver = new IntersectionObserver(([entry]) => {
      if (entry.target !== this.saveSection) return
      this.saveVisible = entry.intersectionRatio >= 0.3
      this.updateShortcut()
    }, { threshold: 0.3, rootMargin: '0px 0px -96px 0px' })
    this.answers = {}
    this.comments = {}
    this.saveOnReturn = false
    try {
      const draft = JSON.parse(sessionStorage.getItem(this.key))
      if (draft && Date.now() - draft.savedAt < maxAge &&
          (draft.owner === this.owner || draft.owner === 'guest')) {
        this.returningGuest = draft.owner === 'guest' && this.owner !== 'guest' && draft.saveOnReturn
        this.answers = draft.answers || {}
        this.comments = draft.comments || {}
        this.saveOnReturn = draft.saveOnReturn === true
        sessionStorage.setItem(this.key, JSON.stringify({ ...draft, owner: this.owner }))
      } else {
        sessionStorage.removeItem(this.key)
      }
    } catch (_) { /* Storage may be unavailable; in-page choices still work. */ }

    if (this.returningGuest) {
      this.count('signed_in')
    } else if (!this.saveOnReturn) {
      this.count('visit')
    }
    this.onChange = event => {
      if (event.target.matches(answerSelector)) {
        this.answers[event.target.name] = event.target.value
        const ready = this.updateAnswers()
        this.count('started')
        if (ready) this.count('completed')
      } else {
        return
      }
      this.saveDraft()
    }
    this.onComment = event => {
      if (event.target.matches(commentSelector)) {
        this.comments[event.target.name] = event.target.value
        this.saveDraft()
      }
    }
    this.onSubmit = event => {
      if (event.target.id === 'reconsider-email-form') this.count('sign_in')
      if (event.target.id === 'reconsider-code-form') {
        this.saveOnReturn = true
        this.saveDraft()
      }
      if (event.target.id === 'reconsider-form' && !event.target.hasAttribute('phx-submit')) {
        event.preventDefault()
        event.stopImmediatePropagation()
      }
    }
    this.onClick = event => {
      if (event.target.closest('[data-go-save]')) {
        const save = this.el.querySelector('#reconsider-save')
        save.focus({ preventScroll: true })
        save.scrollIntoView({ block: 'center' })
      }

      if (event.target.closest('[data-save-reconsider-draft] a')) this.count('sign_in')
      if (event.target.closest('[data-save-reconsider-draft] a, a[data-save-reconsider-draft]')) {
        this.saveOnReturn = true
        this.saveDraft()
      }
    }
    this.el.addEventListener('change', this.onChange)
    this.el.addEventListener('input', this.onComment)
    this.el.addEventListener('submit', this.onSubmit, true)
    this.el.addEventListener('click', this.onClick)
    this.updated()
    this.el.querySelectorAll(commentSelector).forEach(input => {
      if (input.value.trim()) input.closest('details').open = true
    })
    this.resumeDraft()
  },

  updated() {
    const section = this.el.querySelector('#reconsider-save')
    if (section !== this.saveSection) {
      this.saveObserver.disconnect()
      this.saveSection = section
      this.saveVisible = false
      if (section) this.saveObserver.observe(section)
    }
    if (this.el.dataset.completed === 'true') {
      this.answers = {}
      this.comments = {}
      this.saveOnReturn = false
      try { sessionStorage.removeItem(this.key) } catch (_) { /* No stored draft. */ }
      return
    }
    this.el.querySelectorAll(answerSelector).forEach(input => {
      if (Object.hasOwn(this.answers, input.name)) {
        input.checked = this.answers[input.name] === input.value
      }
    })
    this.el.querySelectorAll(commentSelector).forEach(input => {
      const saved = this.comments[input.name]
      if (typeof saved === 'string' && input.value !== saved) {
        input.value = saved
      }
    })
    this.updateAnswers()
  },

  count(stage) {
    if (this.counted.has(stage)) return
    this.counted.add(stage)
    this.pushEvent('progress', { stage })
  },

  updateShortcut() {
    const shortcut = this.el.querySelector('[data-go-save]')
    if (shortcut) shortcut.hidden = !this.ready || this.saveVisible
  },

  updateAnswers() {
    let ready = false
    const progress = this.el.querySelector('#reconsider-progress')
    if (progress) {
      const questions = [...this.el.querySelectorAll('#reconsider-form fieldset[id^="statement-"]')]
      const counts = questions.map(q => q.querySelectorAll('input[type="radio"]:checked').length)
      const answered = counts.filter(count => count === 2).length
      progress.hidden = !counts.some(Boolean)
      progress.querySelector('[data-count]').textContent = answered
      ready = answered === questions.length
      this.ready = ready
      this.updateShortcut()
      const title = this.el.querySelector('[data-save-title]')
      if (title) {
        title.hidden = ready
        this.el.querySelector('[data-ready-title]').hidden = !ready
      }
    }

    this.el.querySelectorAll('[data-reconsider-comment-field]').forEach(field => {
      field.hidden = !field.closest('fieldset').querySelector('[data-reconsider-after-vote]:checked')
    })
    return ready
  },

  resumeDraft() {
    const url = new URL(window.location.href)
    const returning = url.searchParams.get('save_draft') === 'true'
    if (returning) {
      url.searchParams.delete('save_draft')
      window.history.replaceState(window.history.state, '', url)
    }

    const shouldSave = returning && this.saveOnReturn
    if (shouldSave) {
      this.saveOnReturn = false
      this.saveDraft()
    }

    const form = this.el.querySelector('form#reconsider-form[phx-submit]')
    if (shouldSave && form?.checkValidity()) form.requestSubmit()
  },

  saveDraft() {
    try {
      sessionStorage.setItem(this.key, JSON.stringify({
        answers: this.answers,
        comments: this.comments,
        saveOnReturn: this.saveOnReturn,
        owner: this.owner,
        savedAt: Date.now()
      }))
    } catch (_) { /* Keep the current draft in memory. */ }
  },

  destroyed() {
    this.saveObserver.disconnect()
    this.el.removeEventListener('change', this.onChange)
    this.el.removeEventListener('input', this.onComment)
    this.el.removeEventListener('submit', this.onSubmit, true)
    this.el.removeEventListener('click', this.onClick)
  }
}
