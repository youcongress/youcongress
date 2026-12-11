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
    this.comments = {}
    try {
      const draft = JSON.parse(sessionStorage.getItem(this.key))
      if (draft && Date.now() - draft.savedAt < maxAge &&
          (draft.owner === this.owner || draft.owner === 'guest')) {
        this.answers = draft.answers || {}
        this.delegates = draft.delegates || {}
        this.comments = draft.comments || {}
        sessionStorage.setItem(this.key, JSON.stringify({ ...draft, owner: this.owner }))
      } else {
        sessionStorage.removeItem(this.key)
      }
    } catch (_) { /* Storage may be unavailable; in-page choices still work. */ }

    this.onChange = event => {
      if (event.target.matches(answerSelector)) {
        this.answers[event.target.name] = event.target.value
        this.updateCommentVisibility()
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
        this.pushEvent('delegate-keydown', { key: event.key })
      }
    }
    this.el.addEventListener('change', this.onChange)
    this.el.addEventListener('input', this.onComment)
    this.el.addEventListener('submit', this.onSubmit, true)
    this.el.addEventListener('keydown', this.onSearchKey)
    this.updated()
  },

  updated() {
    if (this.el.dataset.completed === 'true') {
      this.answers = {}
      this.delegates = {}
      this.comments = {}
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
    this.updateCommentVisibility()
  },

  updateCommentVisibility() {
    this.el.querySelectorAll('[data-reconsider-comment-field]').forEach(field => {
      field.hidden = !field.closest('fieldset').querySelector('[data-reconsider-after-vote]:checked')
    })
  },

  saveDraft() {
    try {
      sessionStorage.setItem(this.key, JSON.stringify({
        answers: this.answers,
        delegates: this.delegates,
        comments: this.comments,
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
  }
}
