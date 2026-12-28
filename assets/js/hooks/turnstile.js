const Turnstile = {
  mounted() {
    const siteKey = this.el.dataset.sitekey;
    if (!siteKey) return;

    this.handleEvent("reset_turnstile", () => {
      if (this.widgetId) {
        window.turnstile.reset(this.widgetId);
        // Clear the input value so we don't submit an old token
        const input = this.el.querySelector('input[name="cf-turnstile-response"]');
        if (input) input.value = "";
      }
    });

    const email = this.el.hasAttribute("data-load-on-email") &&
      this.el.closest("form")?.querySelector('input[type="email"]');
    if (email && email !== document.activeElement) {
      email.addEventListener("focus", () => this.loadWidget(siteKey), { once: true });
    } else {
      this.loadWidget(siteKey);
    }
  },

  loadWidget(siteKey) {
    if (!window.turnstile) {
      const script = document.createElement("script");
      script.src =
        "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
      script.async = true;
      script.onload = () => this.renderWidget(siteKey);
      document.head.appendChild(script);
    } else {
      this.renderWidget(siteKey);
    }
  },

  renderWidget(siteKey) {
    if (!this.el.isConnected) return;
    this.widgetId = window.turnstile.render(this.el, {
      sitekey: siteKey,
      callback: (token) => {
        // Set the token in a hidden input so it's submitted with the form
        // We put it inside this.el (which has phx-update="ignore") so it isn't wiped by LiveView patches
        let input = this.el.querySelector('input[name="cf-turnstile-response"]');
        if (!input) {
          input = document.createElement("input");
          input.type = "hidden";
          input.name = "cf-turnstile-response";
          this.el.appendChild(input);
        }
        input.value = token;
      },
    });
  },
};

export default Turnstile;
