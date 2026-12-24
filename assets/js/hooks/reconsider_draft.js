const answerSelector = '#reconsider-form input[type="radio"]'
const delegateSelector = '#reconsider-form input[type="checkbox"][name="response[delegate_ids][]"]'
const commentSelector = '#reconsider-form textarea[data-reconsider-comment]'
const searchKeys = ['ArrowDown', 'ArrowUp', 'Enter', 'Escape']
const maxAge = 24 * 60 * 60 * 1000

// Drafts stay in this tab, including across authentication redirects. Never
// push them to LiveView before the existing account consent flow completes.
export default {
  mounted() {
    this.key = this.el.dataset.draftKey
    this.owner = this.el.dataset.draftOwner
    this.answers = {}
    this.delegates = {}
    this.extraDelegates = new Map()
    this.comments = {}
    this.saveOnReturn = false
    try {
      const draft = JSON.parse(sessionStorage.getItem(this.key))
      if (draft && Date.now() - draft.savedAt < maxAge &&
          (draft.owner === this.owner || draft.owner === 'guest')) {
        this.answers = draft.answers || {}
        this.delegates = draft.delegates || {}
        this.extraDelegates = new Map(draft.extraDelegates || [])
        this.comments = draft.comments || {}
        this.saveOnReturn = draft.saveOnReturn === true
        sessionStorage.setItem(this.key, JSON.stringify({ ...draft, owner: this.owner }))
      } else {
        sessionStorage.removeItem(this.key)
      }
    } catch (_) { /* Storage may be unavailable; in-page choices still work. */ }

    this.onChange = event => {
      if (event.target.matches(answerSelector)) {
        this.answers[event.target.name] = event.target.value
        this.updateAnswers()
      } else if (event.target.matches(delegateSelector)) {
        this.delegates[event.target.value] = event.target.checked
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
      if (event.target.id === 'reconsider-form' && !event.target.hasAttribute('phx-submit')) {
        event.preventDefault()
        event.stopImmediatePropagation()
      }
    }
    this.onSearchKey = event => {
      if (!event.isComposing && event.target.id === 'reconsider-delegate-search' &&
          searchKeys.includes(event.key)) {
        event.preventDefault()
        if (event.key === 'Enter' && this.el.dataset.draftConsented !== 'true') {
          document.getElementById(event.target.getAttribute('aria-activedescendant'))?.click()
        } else {
          this.pushEvent('delegate-keydown', { key: event.key })
        }
      }
    }
    this.onClick = event => {
      if (event.target.closest('[data-go-save]')) {
        const save = this.el.querySelector('#reconsider-save')
        save.focus({ preventScroll: true })
        save.scrollIntoView({ block: 'center' })
      }

      if (event.target.closest('[data-save-reconsider-draft] a, a[data-save-reconsider-draft]')) {
        this.saveOnReturn = true
        this.saveDraft()
      }

      const option = event.target.closest('[data-reconsider-draft-delegate]')
      if (option) {
        this.extraDelegates.set(option.dataset.reconsiderDraftDelegate, option.dataset.reconsiderDraftDelegateName)
        this.saveDraft()
        this.renderDraftDelegates()
        const search = this.el.querySelector('#reconsider-delegate-search')
        search.value = ''
        search.dispatchEvent(new Event('input', { bubbles: true }))
        return
      }

      const remove = event.target.closest('[data-reconsider-remove-delegate]')
      if (remove && this.extraDelegates.delete(remove.dataset.reconsiderRemoveDelegate)) {
        this.saveDraft()
        this.renderDraftDelegates()
      }
    }
    this.el.addEventListener('change', this.onChange)
    this.el.addEventListener('input', this.onComment)
    this.el.addEventListener('submit', this.onSubmit, true)
    this.el.addEventListener('keydown', this.onSearchKey)
    this.el.addEventListener('click', this.onClick)
    this.updated()
    this.el.querySelectorAll(commentSelector).forEach(input => {
      if (input.value.trim()) input.closest('details').open = true
    })
    this.renderDraftDelegates()
    this.resumeDraft()
  },

  updated() {
    if (this.el.dataset.completed === 'true') {
      this.answers = {}
      this.delegates = {}
      this.extraDelegates.clear()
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
    this.el.querySelectorAll(delegateSelector).forEach(input => {
      if (Object.hasOwn(this.delegates, input.value)) {
        input.checked = this.delegates[input.value]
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

  updateAnswers() {
    const progress = this.el.querySelector('#reconsider-progress')
    if (progress) {
      const questions = [...this.el.querySelectorAll('#reconsider-form fieldset[id^="statement-"]')]
      const counts = questions.map(q => q.querySelectorAll('input[type="radio"]:checked').length)
      const answered = counts.filter(count => count === 2).length
      progress.hidden = !counts.some(Boolean)
      progress.querySelector('[data-count]').textContent = answered
      const ready = answered === questions.length
      progress.querySelector('[data-go-save]').hidden = !ready
      const title = this.el.querySelector('[data-save-title]')
      if (title) {
        title.hidden = ready
        this.el.querySelector('[data-ready-title]').hidden = !ready
      }
    }

    this.el.querySelectorAll('[data-reconsider-comment-field]').forEach(field => {
      field.hidden = !field.closest('fieldset').querySelector('[data-reconsider-after-vote]:checked')
    })
  },

  renderDraftDelegates() {
    const section = this.el.querySelector('#reconsider-draft-delegates')
    if (!section) return

    section.hidden = this.extraDelegates.size === 0
    const list = section.querySelector('[data-draft-delegate-list]')
    const template = section.querySelector('[data-draft-delegate-row]')
    const rows = [...this.extraDelegates].map(([id, name]) => {
      const row = template.content.cloneNode(true)
      row.querySelector('[data-draft-delegate-label]').textContent = name
      const remove = row.querySelector('button')
      remove.dataset.reconsiderRemoveDelegate = id
      remove.setAttribute('aria-label', `Remove ${name}`)
      return row
    })
    list.replaceChildren(...rows)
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

    this.restoreDraftDelegates(() => {
      const form = this.el.querySelector('form#reconsider-form[phx-submit]')
      if (shouldSave && form?.checkValidity()) form.requestSubmit()
    })
  },

  restoreDraftDelegates(onRestored = () => {}) {
    if (this.el.dataset.draftConsented === 'true' && this.extraDelegates.size > 0) {
      this.pushEvent('restore-draft-delegates', { ids: [...this.extraDelegates.keys()] }, onRestored)
    } else {
      onRestored()
    }
  },

  reconnected() {
    this.restoreDraftDelegates()
  },

  saveDraft() {
    try {
      sessionStorage.setItem(this.key, JSON.stringify({
        answers: this.answers,
        delegates: this.delegates,
        extraDelegates: [...this.extraDelegates],
        comments: this.comments,
        saveOnReturn: this.saveOnReturn,
        owner: this.owner,
        savedAt: Date.now()
      }))
    } catch (_) { /* Keep the current draft in memory. */ }
  },

  destroyed() {
    this.el.removeEventListener('change', this.onChange)
    this.el.removeEventListener('input', this.onComment)
    this.el.removeEventListener('submit', this.onSubmit, true)
    this.el.removeEventListener('keydown', this.onSearchKey)
    this.el.removeEventListener('click', this.onClick)
  }
}
