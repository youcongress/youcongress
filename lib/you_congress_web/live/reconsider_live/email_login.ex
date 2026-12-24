defmodule YouCongressWeb.ReconsiderLive.EmailLogin do
  @moduledoc "Same-tab passwordless sign-in for a guest with a local Reconsider draft."
  use YouCongressWeb, :live_component
  alias YouCongress.{Accounts, RateLimiter, Turnstile}
  alias YouCongress.Accounts.{User, UserNotifier, UserToken}

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       email: "",
       challenge: nil,
       error: nil,
       token: nil,
       site_key: Application.get_env(:you_congress, :turnstile_site_key)
     )}
  end

  @impl true
  def handle_event("send-code", %{"email" => email} = params, socket) when is_binary(email) do
    email = email |> String.trim() |> User.normalize_email()
    socket = assign(socket, email: email, challenge: nil, error: nil)

    with true <- Accounts.change_passwordless_registration(%User{}, %{"email" => email}).valid?,
         {:ok, _} <- Turnstile.verify(params["cf-turnstile-response"]),
         :ok <- RateLimiter.check(:registration_email, email, 3, 3600),
         :ok <- RateLimiter.check(:email_delivery_global, :global, 10_000, 86_400),
         {code, record} = UserToken.build_confirmation_code(%User{email: email}),
         {:ok, _} <- UserNotifier.deliver_sign_in_code(email, code) do
      # Keep the challenge only in this connection. A new request replaces it.
      challenge = %{
        hash: record.token,
        remaining: 5,
        expires: System.monotonic_time(:second) + 600
      }

      {:noreply, assign(socket, :challenge, challenge)}
    else
      _ ->
        {:noreply,
         socket
         |> assign(
           :error,
           gettext("Could not send a code. Check your email address or try again later.")
         )
         |> push_event("reset_turnstile", %{})}
    end
  end

  def handle_event("change-email", _, socket) do
    {:noreply, assign(socket, challenge: nil, error: nil)}
  end

  def handle_event(
        "verify-code",
        %{"code" => code},
        %{assigns: %{challenge: %{} = challenge}} = socket
      )
      when is_binary(code) do
    cond do
      System.monotonic_time(:second) >= challenge.expires ->
        {:noreply,
         assign(socket, challenge: nil, error: gettext("Code expired. Request a new one."))}

      Plug.Crypto.secure_compare(challenge.hash, UserToken.hash_token(String.trim(code))) ->
        sign_in(assign(socket, :challenge, nil))

      challenge.remaining <= 1 ->
        {:noreply,
         assign(socket, challenge: nil, error: gettext("Too many attempts. Request a new code."))}

      true ->
        {:noreply,
         assign(socket,
           challenge: %{challenge | remaining: challenge.remaining - 1},
           error: gettext("Incorrect code. Try again.")
         )}
    end
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp sign_in(socket) do
    email = socket.assigns.email

    case Accounts.get_user_by_email(email) || register(email) do
      %User{} = user ->
        {:noreply, assign(socket, token: Accounts.issue_magic_login_token(user), error: nil)}

      _ ->
        {:noreply, assign(socket, :error, gettext("Could not sign in. Please try again."))}
    end
  end

  defp register(email) do
    case Accounts.register_passwordless_user(%{"email" => email}, %{
           "name" => "YouCongress participant"
         }) do
      {:ok, %{user: user}} -> user
      _ -> nil
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="mx-auto mt-4 max-w-sm">
      <p class="mb-3 text-center text-sm text-gray-600">{gettext("or use email")}</p>
      <%= cond do %>
        <% @token -> %>
          <.form
            for={%{}}
            action={~p"/log_in/magic-link/#{@token}"}
            id="reconsider-sign-in"
            phx-trigger-action={true}
          >
            <input type="hidden" name="return_to" value={@return_to} />
          </.form>
        <% @challenge -> %>
          <form
            id="reconsider-code-form"
            phx-submit="verify-code"
            phx-target={@myself}
            class="space-y-3"
          >
            <label for="reconsider-code" class="block text-sm font-medium text-gray-800">
              {gettext("Enter the six-digit code sent to %{email}. It expires in 10 minutes.",
                email: @email
              )}
            </label>
            <input
              id="reconsider-code"
              name="code"
              autocomplete="one-time-code"
              inputmode="numeric"
              pattern="[0-9]{6}"
              maxlength="6"
              required
              class="w-full rounded-lg border-gray-300 text-center text-xl tracking-widest"
            />
            <button
              type="submit"
              class="w-full rounded-lg bg-indigo-600 px-4 py-3 font-semibold text-white hover:bg-indigo-500"
            >{gettext("Verify and continue")}</button>
            <button
              type="button"
              phx-click="change-email"
              phx-target={@myself}
              class="text-sm text-indigo-700 underline"
            >{gettext("Change email or request another code")}</button>
          </form>
        <% true -> %>
          <form
            id="reconsider-email-form"
            phx-submit="send-code"
            phx-target={@myself}
            class="space-y-3"
          >
            <input
              aria-label={gettext("Email")}
              type="email"
              name="email"
              value={@email}
              required
              maxlength="160"
              autocomplete="email"
              placeholder={gettext("Enter your email")}
              class="w-full rounded-lg border-gray-300 py-3"
            />
            <div
              :if={@site_key}
              id="reconsider-turnstile"
              data-sitekey={@site_key}
              phx-hook="Turnstile"
              phx-update="ignore"
            >
            </div>
            <button
              type="submit"
              phx-disable-with={gettext("Sending…")}
              class="w-full rounded-lg bg-indigo-600 px-4 py-3 font-semibold text-white hover:bg-indigo-500"
            >{gettext("Email me a code")}</button>
            <p class="text-xs text-gray-600">
              {gettext("If you’re new, verifying creates a YouCongress account.")}
            </p>
          </form>
      <% end %>
      <p :if={@error} role="alert" class="mt-2 text-sm text-red-700">{@error}</p>
    </div>
    """
  end
end
