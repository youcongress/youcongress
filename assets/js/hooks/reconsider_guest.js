// Keep votes off the authenticated LiveView connection until account transfer.
// The browser holds the encrypted receipt. A retry reuses the same operation.
export default class GuestResponse {
  constructor(hook) {
    this.hook = hook
    this.el = hook.el
    this.page = Number(this.el.dataset.pageId)
    this.version = Number(this.el.dataset.resultsVersion)
    this.key = 'reconsider-receipt:' + this.page
    this.guest = hook.owner === 'guest'
    this.queue = Promise.resolve()
    this.storageChanged = event => {
      if (event.key === this.key && event.newValue !== event.oldValue) this.restore()
    }
    window.addEventListener('storage', this.storageChanged)
    hook.handleEvent('guest-transferred', () => {
      if (this.submittedReceipt === this.receipt) this.clear()
    })
    hook.handleEvent('guest-unavailable', () => {
      if (this.submittedReceipt === this.receipt) this.clear()
    })
  }

  get receipt() {
    try {
      const record = JSON.parse(localStorage.getItem(this.key))
      const version = record?.version ?? 0
      if (version > this.version) return null
      if (version === this.version && record?.expires > Date.now()) return record.receipt
      if (record) {
        localStorage.removeItem(this.key)
        this.expired = true
      }
    } catch (_) { /* A missing receipt never authorizes subtraction. */ }
    return null
  }

  clear() {
    try {
      localStorage.removeItem(this.key)
      sessionStorage.removeItem(this.key)
    } catch (_) { /* Storage is disabled. */ }
    this.sync()
  }

  sync() {
    const transfer = this.el.querySelector('#guest-transfer')
    if (transfer) transfer.hidden = !this.receipt
    const remove = this.el.querySelector('[data-guest-remove]')
    if (remove) remove.hidden = !this.receipt || this.busy
    const auth = this.el.querySelector('#reconsider-auth')
    if (auth) auth.inert = Boolean(this.busy || this.unconfirmed)
  }

  async post(operation) {
    this.requestReceipt = operation.receipt
    const response = await fetch(this.el.dataset.guestUrl, {
      method: 'POST', credentials: 'omit', referrerPolicy: 'no-referrer',
      mode: 'same-origin', cache: 'no-store', redirect: 'error',
      headers: { 'Content-Type': 'application/json', 'X-Reconsider': '1' },
      signal: AbortSignal.timeout(15000),
      body: JSON.stringify({ page: this.page, ...operation })
    })
    if (!response.ok) throw new Error(String(response.status))
    return response.json()
  }

  run(task) {
    const pending = this.el.querySelector('[data-guest-pending]')
    const error = this.el.querySelector('[data-guest-error]')
    const retry = this.el.querySelector('[data-guest-retry]')
    this.busy = true
    this.sync()
    pending.hidden = false
    this.queue = this.queue.then(async () => {
      this.retry = null
      this.unconfirmed = false
      error.hidden = retry.hidden = true
      try {
        if (navigator.locks) await navigator.locks.request(this.key, task)
        else await task()
      } catch (e) {
        const unavailable = e.message === '409'
        if (unavailable) {
          sessionStorage.removeItem(this.key)
          if (this.receipt === this.requestReceipt) {
            this.clear()
            this.reset()
          }
        } else {
          this.retry = () => this.run(task)
          retry.hidden = false
        }
        const storageError = ['SecurityError', 'QuotaExceededError'].includes(e.name)
        this.unconfirmed = !storageError && !unavailable && Boolean(sessionStorage.getItem(this.key))
        error.textContent = storageError ? this.el.dataset.storageError :
          unavailable ? this.el.dataset.receiptError :
          e.message === '429' ? this.el.dataset.limitError : this.el.dataset.saveError
        error.hidden = false
      }
    })
    const last = this.queue
    last.then(() => {
      if (last !== this.queue) return
      this.busy = false
      pending.hidden = true
      this.sync()
    })
  }

  pendingSave() {
    const pending = JSON.parse(sessionStorage.getItem(this.key))
    if (pending && (pending.version ?? 0) === this.version && pending.time * 1000 > Date.now() - 600000 &&
        pending.receipt === this.receipt) return pending
    sessionStorage.removeItem(this.key)
    return null
  }

  restore() {
    this.sync()
    if (!this.guest) return
    this.run(async () => {
      const pending = this.pendingSave()
      if (pending) await this.commit(pending)
      const receipt = this.receipt
      if (!receipt) {
        if (this.expired || this.hook.countedGuest) this.reset()
        return
      }
      const version = this.version
      const { answers } = await this.post({ action: 'restore', receipt })
      if (version !== this.version) return
      for (const [id, answer] of Object.entries(answers)) {
        for (const [moment, value] of Object.entries(answer)) {
          this.hook.answers[`response[answers][${id}][${moment}]`] = value
        }
      }
      this.hook.updated()
      this.hook.pushEvent('guest-counted', { counted: true, version: this.version })
    })
  }

  save() {
    const version = this.version
    const answers = {}
    this.el.querySelectorAll('#reconsider-form fieldset[id^=statement-]').forEach(field => {
      const id = field.id.slice('statement-'.length)
      answers[id] = {}
      field.querySelectorAll('input[type=radio]:checked').forEach(input => {
        answers[id][input.hasAttribute('data-reconsider-after-vote') ? 'after' : 'before'] = input.value
      })
    })
    this.run(async () => {
      // Verify receipt storage before committing anything to the totals.
      const probe = this.key + ':probe'
      localStorage.setItem(probe, '1')
      localStorage.removeItem(probe)
      const pending = this.pendingSave()
      if (pending) {
        await this.commit(pending)
        if (JSON.stringify(pending.answers) === JSON.stringify(answers)) return
      }
      if (version !== this.version) return
      const operation = { action: 'save', version, request: crypto.randomUUID(),
        time: Math.floor(Date.now() / 1000), answers, receipt: this.receipt }
      sessionStorage.setItem(this.key, JSON.stringify(operation))
      await this.commit(operation)
    })
  }

  async commit(operation) {
    const { receipt } = await this.post(operation)
    if ((operation.version ?? 0) !== this.version) return
    localStorage.setItem(this.key, JSON.stringify({ receipt, version: this.version, expires: (operation.time + 30 * 86400) * 1000 }))
    sessionStorage.removeItem(this.key)
    this.hook.pushEvent('guest-counted', { counted: true, version: this.version })
  }

  remove() {
    if (!confirm(this.el.dataset.removeConfirm)) return
    this.run(async () => {
      await this.post({ action: 'remove', receipt: this.receipt })
      this.clear()
      this.reset()
    })
  }

  reset() {
    this.expired = false
    this.hook.answers = {}
    this.hook.comments = {}
    sessionStorage.removeItem(this.hook.key)
    this.el.querySelectorAll('input[type=radio]').forEach(input => { input.checked = false })
    this.el.querySelectorAll('[data-reconsider-comment]').forEach(input => { input.value = '' })
    this.hook.updateAnswers()
    this.hook.pushEvent('guest-counted', { counted: false, version: this.version })
  }

  claim() {
    if (this.receipt && this.el.dataset.canTransfer === 'true') {
      this.submittedReceipt = this.receipt
      this.hook.pushEvent('claim-guest', { receipt: this.submittedReceipt })
    }
  }

  destroy() {
    window.removeEventListener('storage', this.storageChanged)
  }
}
