defmodule YouCongressWeb.UserRegistrationLive do
  use YouCongressWeb, :live_view

  require Logger

  alias YouCongress.FeatureFlags
  alias YouCongress.Accounts
  alias YouCongress.Accounts.{Permissions, SignInCode, User}
  alias YouCongress.Accounts.SmsVerification
  alias YouCongress.RateLimiter
  alias YouCongress.Track
  alias YouCongress.Turnstile
  alias YouCongressWeb.ReturnTo

  @max_email_code_attempts 3
  @email_code_lock_seconds 60
  @verification_window_seconds 15 * 60
  @delivery_window_seconds 60 * 60

  def render(assigns) do
    ~H"""
    <div
      id="registration-flow"
      class="mx-auto max-w-sm"
      phx-hook="SessionLogin"
      data-step={@step}
      data-hide-targets={Enum.join(@hide_targets || [], ",")}
      data-reload-on-login={@reload_on_login}
    >
      <%= if @step == :enter_email do %>
        <%= unless @embedded do %>
          <div class="mt-6 space-y-3">
            <.link
              href={ReturnTo.auth_path(:google, @pending_actions, @return_to)}
              class="w-full inline-flex justify-center items-center py-2 px-4 border border-gray-300 rounded-md shadow-sm bg-white text-gray-700 text-sm font-medium hover:bg-gray-50"
            >
              <svg class="w-5 h-5 mr-2" viewBox="0 0 24 24">
                <path
                  fill="#4285F4"
                  d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
                />
                <path
                  fill="#34A853"
                  d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
                />
                <path
                  fill="#FBBC05"
                  d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
                />
                <path
                  fill="#EA4335"
                  d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
                />
              </svg>
              Sign up with Google
            </.link>
            <%= if FeatureFlags.enabled?(:log_in_with_x) do %>
              <.link
                href={ReturnTo.auth_path(:x, @pending_actions, @return_to)}
                class="w-full inline-flex justify-center items-center py-2 px-4 border border-gray-300 rounded-md shadow-sm bg-black text-white text-sm font-medium hover:bg-gray-800"
              >
                <svg class="w-5 h-5 mr-2" viewBox="0 0 24 24" fill="currentColor">
                  <path d="M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z" />
                </svg>
                Sign up with X
              </.link>
            <% end %>
          </div>

          <div class="my-4">
            <div class="relative">
              <div class="absolute inset-0 flex items-center">
                <div class="w-full border-t border-gray-300"></div>
              </div>
              <div class="relative flex justify-center text-sm">
                <span class="px-2 bg-white text-gray-500">or</span>
              </div>
            </div>
          </div>

          <.header class="text-center">
            Sign up
            <:subtitle>
              Already registered?
              <.link
                navigate={ReturnTo.log_in_path(@pending_actions, @return_to)}
                class="font-semibold text-brand hover:underline"
              >
                Log in
              </.link>
              to your account now.
            </:subtitle>
          </.header>
        <% end %>
        <.simple_form
          for={@form}
          id="registration_form"
          phx-submit="save_email"
          phx-change="validate"
          method="post"
        >
          <.error :if={@check_errors}>
            Oops, something went wrong! Please check the errors below.
          </.error>

          <.input field={@form[:name]} type="text" label="Name" required />
          <.input field={@form[:email]} type="email" label="Email" required />

          <div
            :if={@turnstile_site_key}
            id="turnstile-widget"
            phx-hook="Turnstile"
            data-sitekey={@turnstile_site_key}
            phx-update="ignore"
            class="mt-4"
          >
          </div>

          <:actions>
            <.button phx-disable-with="Sending code..." class="w-full">
              Email me a code
            </.button>
          </:actions>
        </.simple_form>
      <% end %>

      <%= if @step == :confirm_x_profile do %>
        <.header class="text-center">
          Complete Your Profile
          <:subtitle>
            Please confirm your name and add your email address
          </:subtitle>
        </.header>

        <.simple_form
          for={@form}
          id="x_profile_form"
          phx-submit="save_x_profile"
          phx-change="validate_x_profile"
          method="post"
        >
          <.error :if={@check_errors}>
            Oops, something went wrong! Please check the errors below.
          </.error>

          <.input field={@form[:name]} type="text" label="Name" required />
          <.input field={@form[:email]} type="email" label="Email" required />

          <:actions>
            <.button phx-disable-with="Saving..." class="w-full">Continue</.button>
          </:actions>
        </.simple_form>
      <% end %>

      <%= if @step == :signing_in do %>
        <.form
          for={%{}}
          id="signup-sign-in"
          action={~p"/log_in/magic-link/#{@login_token}"}
          phx-trigger-action={true}
        >
          <input type="hidden" name="return_to" value={@return_to} />
        </.form>
      <% end %>

      <%= if @step in [:check_signup_code, :check_email] do %>
        <.header class="text-center">
          Enter your confirmation code
          <:subtitle>
            <%= if @step == :check_signup_code do %>
              We sent a six-digit code to {@signup_email}. Enter it here within 10 minutes to sign in.
            <% else %>
              We sent a six-digit code to {@user.email}. Codes expire 24 hours after we send them.
            <% end %>
          </:subtitle>
        </.header>

        <.simple_form
          for={@form}
          id="email_verification_form"
          phx-submit="verify_email"
          method="post"
        >
          <.error :if={@check_errors}>
            Oops, something went wrong! Please check the errors below.
          </.error>

          <p
            :if={@step == :check_signup_code && @signup_error}
            role="alert"
            class="text-sm text-red-700"
          >
            {@signup_error}
          </p>
          <div
            :if={email_code_locked?(@email_code_locked_until)}
            class="rounded-md bg-yellow-50 text-yellow-800 text-sm p-3"
          >
            Too many attempts. Please wait {email_code_lock_remaining(@email_code_locked_until)} seconds before trying again.
          </div>

          <.input
            field={@form[:email_verification_code]}
            type="text"
            label="6-digit code"
            inputmode="numeric"
            autocomplete="one-time-code"
            pattern="[0-9]{6}"
            placeholder="123456"
            maxlength="6"
            required
          />

          <:actions>
            <.button
              phx-disable-with="Verifying..."
              class="w-full"
              disabled={email_code_locked?(@email_code_locked_until)}
            >
              Verify email
            </.button>
          </:actions>
        </.simple_form>

        <div class="mt-4 text-center text-sm text-gray-600">
          <p>Didn't get a code? Check your spam folder or request a new one.</p>
          <.link href="#" phx-click="resend_email" class="text-blue-600 hover:underline">
            Resend code
          </.link>
          <button
            :if={@step == :check_signup_code}
            type="button"
            phx-click="change-email"
            class="ml-3 text-blue-600 hover:underline"
          >
            Change email
          </button>
        </div>
      <% end %>

      <%= if @step == :enter_mobile_phone do %>
        <.header class="text-center text-xs">
          Enter your mobile phone number
          <:subtitle>
            This verification helps us mitigate spam and abuse.
            <span class="block">You can always skip this step and add your number later.</span>
          </:subtitle>
        </.header>

        <.simple_form
          for={@form}
          id="phone_form"
          phx-submit="save_phone_number"
          phx-change="validate"
          method="post"
        >
          <.error :if={@check_errors}>
            Please enter a valid phone number.
          </.error>

          <.input
            field={@form[:phone_number]}
            type="tel"
            label="Mobile phone number with country code"
            placeholder="+1 555 555 5555"
            required
          />

          <:actions>
            <.button phx-disable-with="Sending code..." class="w-full">
              Send Verification Code
            </.button>
          </:actions>
        </.simple_form>

        <div class="mt-4 text-center">
          <.link
            href="#"
            phx-click="skip_phone"
            class="text-sm text-gray-600 hover:text-gray-800 underline"
          >
            Maybe later
          </.link>
        </div>
      <% end %>

      <%= if @step == :validate_phone do %>
        <.header class="text-center">
          Verify your phone number
          <:subtitle>
            We've sent a code to {@user.phone_number}
            <span class="block text-xs text-gray-500">You can skip this step and verify later.</span>
          </:subtitle>
        </.header>

        <.simple_form
          for={@form}
          id="phone_verification_form"
          phx-submit="verify_phone"
          phx-change="validate"
          method="post"
        >
          <.error :if={@check_errors}>
            Oops, something went wrong! Please check the errors below.
          </.error>

          <.input
            field={@form[:phone_verification_code]}
            type="text"
            label="Code"
            placeholder="XXXXXX"
            required
          />

          <:actions>
            <.button phx-disable-with="Verifying..." class="w-full">
              Verify and Complete Registration
            </.button>
          </:actions>
        </.simple_form>

        <div class="mt-4 text-center">
          <.link href="#" phx-click="resend_phone_code" class="text-sm text-blue-600 hover:underline">
            Change phone number or/and resend code
          </.link>
          <span class="mx-2 text-gray-400">|</span>
          <.link
            href="#"
            phx-click="skip_phone"
            class="text-sm text-gray-600 hover:text-gray-800 underline"
          >
            Maybe later
          </.link>
        </div>
      <% end %>
    </div>
    """
  end

  def mount(params, session, socket) do
    params = normalize_params(params)
    socket = assign_current_user(socket, session["user_token"])
    {delegate_ids, votes, pending_actions} = pending_actions(params, session)

    return_to =
      ReturnTo.sanitize(
        params["return_to"] || session["return_to"] || session["registration_return_to"]
      )

    socket =
      socket
      |> assign(:delegate_ids, delegate_ids)
      |> assign(:votes, votes)
      |> assign(:pending_actions, pending_actions)
      |> assign(:return_to, return_to)
      |> assign(:phone_setup?, params["phone"] == "true")
      |> assign(:hide_account_completion_banner, true)
      |> assign(:embedded, session["embedded"] || false)
      |> assign(:hide_targets, session["hide_targets"] || [])
      |> assign(:reload_on_login, session["reload_on_login"] || false)

    current_user = socket.assigns.current_user

    step = determine_registration_step(current_user, socket.assigns.phone_setup?)

    if step == :done do
      {:ok, redirect(socket, to: registration_destination(socket))}
    else
      # For X users, preload their name from the author
      initial_values =
        if step == :confirm_x_profile && current_user.author do
          %{name: current_user.author.name}
        else
          %{}
        end

      changeset = changeset_for_step(step, current_user, initial_values)

      turnstile_site_key = Application.get_env(:you_congress, :turnstile_site_key)

      socket =
        socket
        |> assign(:step, step)
        |> assign(:user, current_user)
        |> assign(:email_code_attempts, 0)
        |> assign(:email_code_locked_until, nil)
        |> assign(:session_login_sent, current_user != nil)
        |> assign(:check_errors, false)
        |> assign(:page_title, "Register for an account")
        |> assign(:turnstile_site_key, turnstile_site_key)
        |> assign_form(changeset)

      {:ok, socket, temporary_assigns: [form: nil]}
    end
  end

  defp normalize_params(params) when is_map(params), do: params
  defp normalize_params(_params), do: %{}

  defp pending_actions(%{"pending_actions" => pending_actions}, session)
       when is_binary(pending_actions) do
    pending_actions = YouCongress.PendingActions.without_voting_data(pending_actions)

    case Jason.decode(pending_actions || "null") do
      {:ok, %{"council" => council}} when is_map(council) ->
        {[], %{}, pending_actions}

      {:ok, %{"council_ref" => ref}} when is_binary(ref) ->
        {[], %{}, pending_actions}

      {:ok, %{"reconsideration" => reconsideration}} when is_map(reconsideration) ->
        {[], %{}, pending_actions}

      {:ok, %{"delegate_ids" => delegate_ids, "votes" => votes}}
      when is_list(delegate_ids) and is_map(votes) ->
        {delegate_ids, votes, pending_actions}

      _ ->
        pending_actions(session)
    end
  end

  defp pending_actions(_params, session), do: pending_actions(session)

  defp pending_actions(session) do
    delegate_ids = session["delegate_ids"] || []
    votes = %{}

    pending_actions =
      if delegate_ids != [] or map_size(votes) > 0 do
        Jason.encode!(%{delegate_ids: delegate_ids, votes: votes})
      else
        nil
      end

    {delegate_ids, votes, pending_actions}
  end

  def handle_event(
        "save_email",
        %{"user" => %{"email" => address}} = params,
        %{assigns: %{step: :enter_email}} = socket
      )
      when is_binary(address) do
    turnstile_token = params["cf-turnstile-response"]
    email = address |> String.trim() |> User.normalize_email()
    author_params = Map.take(params["user"], ~w(name))

    with {:turnstile, {:ok, _}} <- {:turnstile, Turnstile.verify(turnstile_token)},
         {:rate_limit, :ok} <-
           {:rate_limit,
            RateLimiter.check(:registration_email, email, 3, @delivery_window_seconds)},
         {:global_rate_limit, :ok} <-
           {:global_rate_limit,
            RateLimiter.check(:registration_global, :global, 5_000, 24 * 60 * 60)},
         {:register, {:ok, %{user: user}}} <-
           {:register, Accounts.register_passwordless_user(%{"email" => email}, author_params)} do
      YouCongress.PendingActions.process(user, socket.assigns.pending_actions)
      send_signup_code(socket, user)
    else
      {:rate_limit, {:error, {:rate_limited, _retry_after}}} ->
        changeset =
          %User{}
          |> Accounts.change_passwordless_registration(params["user"] || %{})
          |> Map.put(:action, :validate)

        {:noreply,
         socket
         |> put_flash(:error, "Too many requests. Please wait before trying again.")
         |> assign_form(changeset)}

      {:global_rate_limit, {:error, {:rate_limited, _retry_after}}} ->
        changeset =
          %User{}
          |> Accounts.change_passwordless_registration(params["user"] || %{})
          |> Map.put(:action, :validate)

        {:noreply,
         socket
         |> put_flash(:error, "Registration is temporarily busy. Please try again later.")
         |> assign_form(changeset)}

      {:turnstile, {:error, _reason}} ->
        changeset =
          %User{}
          |> Accounts.change_passwordless_registration(params["user"] || %{})
          |> Map.put(:action, :validate)

        {:noreply,
         socket
         |> put_flash(:error, "CAPTCHA verification failed. Please try again.")
         |> push_event("reset_turnstile", %{})
         |> assign_form(changeset)}

      {:register, {:error, :user, %Ecto.Changeset{} = changeset, _}} ->
        if user = Accounts.get_user_by_email(email) do
          send_signup_code(socket, user)
        else
          changeset = Ecto.Changeset.put_change(changeset, :name, author_params["name"])

          {:noreply,
           socket
           |> assign(check_errors: true)
           |> push_event("reset_turnstile", %{})
           |> assign_form(changeset)}
        end

      {:register, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Failed to create author")
         |> push_event("reset_turnstile", %{})}
    end
  end

  def handle_event("change-email", _, %{assigns: %{step: :check_signup_code}} = socket) do
    {:noreply,
     socket
     |> assign(step: :enter_email, signup_challenge: nil, check_errors: false)
     |> assign_form(Accounts.change_passwordless_registration(%User{}))}
  end

  def handle_event(
        "verify_email",
        %{"user" => %{"email_verification_code" => code}},
        %{assigns: %{step: :check_signup_code, signup_challenge: challenge}} = socket
      )
      when is_binary(code) do
    case challenge && SignInCode.verify(challenge, code) do
      {:ok, email} ->
        finish_signup(assign(socket, :signup_challenge, nil), email)

      {:incorrect, updated} ->
        signup_error(assign(socket, :signup_challenge, updated), "Incorrect code. Try again.")

      :expired ->
        signup_error(assign(socket, :signup_challenge, nil), "Code expired. Request a new one.")

      :exhausted ->
        signup_error(
          assign(socket, :signup_challenge, nil),
          "Too many attempts. Request a new code."
        )

      _ ->
        signup_error(assign(socket, :signup_challenge, nil), "Request a new code to continue.")
    end
  end

  def handle_event(
        "verify_email",
        %{"user" => %{"email_verification_code" => _code}},
        %{assigns: %{user: nil}} = socket
      ) do
    {:noreply, socket}
  end

  def handle_event("verify_email", %{"user" => %{"email_verification_code" => code}}, socket) do
    user = socket.assigns.user
    socket = maybe_unlock_email_code(socket)
    normalized_code = normalize_code(code)
    changeset = email_code_changeset(%{"email_verification_code" => normalized_code})

    cond do
      not changeset.valid? ->
        {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}

      email_code_locked?(socket.assigns.email_code_locked_until) ->
        verification_error(socket, changeset, "Please wait before trying again.")

      not RateLimiter.allowed?(
        :email_verification_check,
        user.id,
        5,
        @verification_window_seconds
      ) ->
        verification_error(
          socket,
          changeset,
          "Too many attempts. Please wait before trying again."
        )

      true ->
        confirm_email_code(socket, user, normalized_code, changeset)
    end
  end

  def handle_event("save_phone_number", %{"user" => %{"phone_number" => phone_number}}, socket) do
    phone_number = String.replace(phone_number, ~r/\s|\(|\)/, "")

    with :ok <-
           RateLimiter.check(
             :phone_verification_delivery,
             phone_number,
             5,
             @delivery_window_seconds
           ),
         :ok <-
           RateLimiter.check(
             :phone_verification_delivery_account,
             socket.assigns.user.id,
             5,
             @delivery_window_seconds
           ),
         :ok <-
           RateLimiter.check(
             :phone_verification_delivery_global,
             :global,
             1_000,
             24 * 60 * 60
           ),
         {:ok, user} <-
           Accounts.update_user_phone_number(socket.assigns.user, phone_number),
         {:ok, _} <- SmsVerification.send_verification_code(phone_number) do
      Track.event("Phone number saved", user)

      changeset =
        Accounts.change_user_phone_number(user, %{"phone_number" => phone_number})

      socket =
        socket
        |> assign(:step, :validate_phone)
        |> assign(:user, user)
        |> assign_form(changeset)

      {:noreply, socket}
    else
      error ->
        Logger.error("Failed to send verification code: #{inspect(error)}")

        changeset =
          socket.assigns.user
          |> Accounts.change_user_phone_number(%{phone_number: phone_number})
          |> Ecto.Changeset.add_error(
            :phone_number,
            "Failed to send verification code. Please try again later."
          )

        {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}
    end
  end

  def handle_event("verify_phone", %{"user" => %{"phone_verification_code" => code}}, socket) do
    user = socket.assigns.user

    result =
      with :ok <-
             RateLimiter.check(
               :phone_verification_check,
               user.phone_number,
               5,
               @verification_window_seconds
             ),
           :ok <-
             RateLimiter.check(
               :phone_verification_check_account,
               user.id,
               5,
               @verification_window_seconds
             ) do
        SmsVerification.check_verification_code(user.phone_number, code)
      end

    case result do
      {:ok, _response} ->
        case Accounts.confirm_user_phone(user) do
          {:ok, _} ->
            Track.event("Phone number verified", user)
            {:noreply, redirect(socket, to: registration_destination(socket))}

          {:error, changeset} ->
            {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}
        end

      {:error, {:rate_limited, _retry_after}} ->
        changeset =
          user
          |> Accounts.change_user_phone_number(%{phone_number: user.phone_number})
          |> Ecto.Changeset.add_error(
            :phone_verification_code,
            "Too many attempts. Please wait before trying again."
          )

        {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}

      {:error, reason} ->
        changeset =
          user
          |> Accounts.change_user_phone_number(%{phone_number: user.phone_number})
          |> Ecto.Changeset.add_error(
            :phone_verification_code,
            "Invalid verification code: #{reason}"
          )

        {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset = Accounts.change_passwordless_registration(%User{}, user_params)
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  def handle_event("validate_x_profile", %{"user" => user_params}, socket) do
    changeset = Accounts.change_user_email(socket.assigns.user, user_params)
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  def handle_event("save_x_profile", %{"user" => params}, socket) do
    user = socket.assigns.user
    email = params["email"]
    name = params["name"]

    case Accounts.complete_x_user_profile(user, email, name) do
      {:ok, user} ->
        Track.event("X profile completed", user)

        Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))

        socket =
          socket
          |> assign(:step, :check_email)
          |> assign(:user, user)
          |> reset_email_code_state()
          |> assign_form(email_code_changeset())

        {:noreply, socket}

      {:error, changeset} ->
        {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}
    end
  end

  def handle_event("resend_email", _, %{assigns: %{step: :check_signup_code}} = socket) do
    email = socket.assigns.signup_email

    if RateLimiter.allowed?(:registration_email, email, 3, @delivery_window_seconds) do
      send_signup_code(socket, Accounts.get_user_by_email(email))
    else
      signup_error(socket, "Too many requests. Please wait before trying again.")
    end
  end

  def handle_event("resend_email", _params, %{assigns: %{step: :check_email}} = socket) do
    user = socket.assigns.user

    if RateLimiter.allowed?(:confirmation_email, user.email, 3, @delivery_window_seconds) and
         RateLimiter.allowed?(:email_delivery_global, :global, 10_000, 24 * 60 * 60) do
      Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))

      {:noreply,
       socket
       |> reset_email_code_state()
       |> assign_form(email_code_changeset())
       |> put_flash(:info, "A new verification code has been sent to your email.")}
    else
      {:noreply, put_flash(socket, :error, "Too many requests. Please wait before trying again.")}
    end
  end

  def handle_event("resend_phone_code", _params, socket) do
    changeset = Accounts.change_user_phone_number(socket.assigns.user)
    {:noreply, assign(socket, :step, :enter_mobile_phone) |> assign_form(changeset)}
  end

  def handle_event("skip_phone", _params, %{assigns: %{user: %User{} = user}} = socket) do
    case Accounts.dismiss_phone_verification_prompt(user) do
      {:ok, user} ->
        {:noreply, session_login(socket, user, registration_destination(socket))}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "We could not save that choice. Please try again.")}
    end
  end

  def handle_event("skip_phone", _params, socket) do
    {:noreply, redirect(socket, to: registration_destination(socket))}
  end

  defp confirm_email_code(socket, user, normalized_code, changeset) do
    case Accounts.confirm_user_with_code(user, normalized_code) do
      {:ok, updated_user} ->
        Track.event("Email verified", updated_user)
        {:noreply, proceed_after_email_confirmation(socket, updated_user)}

      {:error, :already_confirmed} ->
        {:noreply, proceed_after_email_confirmation(socket, user)}

      {:error, :expired} ->
        verification_error(
          socket,
          changeset,
          "This code has expired. Request a new one and try again."
        )

      {:error, :invalid_code} ->
        socket = increment_email_code_attempts(socket)
        verification_error(socket, changeset, invalid_code_message(socket))

      {:error, _reason} ->
        verification_error(socket, changeset, "We couldn't verify that code. Please try again.")
    end
  end

  defp verification_error(socket, changeset, message) do
    changeset = Ecto.Changeset.add_error(changeset, :email_verification_code, message)
    {:noreply, socket |> assign(check_errors: true) |> assign_form(changeset)}
  end

  defp invalid_code_message(socket) do
    if email_code_locked?(socket.assigns.email_code_locked_until) do
      "Too many attempts. Please wait before trying again."
    else
      "Invalid verification code"
    end
  end

  defp proceed_after_email_confirmation(socket, %User{} = user) do
    step = determine_registration_step(user, socket.assigns.phone_setup?)

    socket =
      socket
      |> assign(:user, user)
      |> reset_email_code_state()

    case step do
      :enter_mobile_phone ->
        socket
        |> assign(:step, step)
        |> session_login(user)
        |> assign_form(changeset_for_step(step, user, %{}))

      :validate_phone ->
        socket
        |> assign(:step, step)
        |> session_login(user)
        |> assign_form(changeset_for_step(step, user, %{}))

      :done ->
        socket
        |> session_login(user, registration_destination(socket))

      _ ->
        socket
    end
  end

  defp determine_registration_step(nil, _phone_setup?), do: :enter_email

  defp determine_registration_step(%User{email: nil}, _phone_setup?), do: :confirm_x_profile

  defp determine_registration_step(%User{email_confirmed_at: nil}, _phone_setup?),
    do: :check_email

  defp determine_registration_step(%User{}, false), do: :done

  defp determine_registration_step(%User{} = user, true) do
    cond do
      not is_nil(user.phone_number_confirmed_at) -> :done
      phone_number_present?(user) -> :validate_phone
      true -> :enter_mobile_phone
    end
  end

  defp registration_destination(socket), do: socket.assigns.return_to || ~p"/"

  defp changeset_for_step(:check_email, _user, _initial_values), do: email_code_changeset()

  defp changeset_for_step(:enter_email, user, initial_values) do
    Accounts.change_passwordless_registration(user || %User{}, initial_values)
  end

  defp changeset_for_step(:enter_mobile_phone, user, _initial_values) do
    Accounts.change_user_phone_number(user || %User{})
  end

  defp changeset_for_step(:validate_phone, user, _initial_values) do
    Accounts.change_user_phone_number(user || %User{}, %{
      "phone_number" => user && user.phone_number
    })
  end

  defp changeset_for_step(_step, user, initial_values) do
    Accounts.change_user_registration(user || %User{}, initial_values)
  end

  defp send_signup_code(socket, user) do
    resending? = socket.assigns.step == :check_signup_code
    email = if user, do: user.email, else: socket.assigns.signup_email

    # Keep guest sign-in separate from confirmation of an authenticated X account.
    # Never attach the submitted account to the socket before proof of email ownership.
    socket =
      assign(socket,
        step: :check_signup_code,
        signup_email: email,
        signup_error: nil,
        check_errors: false
      )

    result =
      if is_nil(user) or Permissions.blocked?(user),
        do: {:ok, nil},
        else: SignInCode.deliver(email)

    case result do
      {:ok, challenge} ->
        socket =
          if resending?, do: put_flash(socket, :info, "A new code has been sent."), else: socket

        {:noreply,
         socket
         |> assign(:signup_challenge, challenge)
         |> assign_form(email_code_changeset())}

      {:error, _} ->
        signup_error(
          assign(socket, :signup_challenge, nil),
          "Could not send a code. Please try again."
        )
    end
  end

  defp signup_error(socket, message) do
    {:noreply, socket |> assign(:signup_error, message) |> assign_form(email_code_changeset())}
  end

  defp finish_signup(socket, email) do
    with %User{} = user <- Accounts.get_user_by_email(email),
         false <- Permissions.blocked?(user) do
      token = Accounts.issue_magic_login_token(user)
      {:noreply, assign(socket, step: :signing_in, login_token: token)}
    else
      _ -> signup_error(socket, "Could not sign in. Please try again.")
    end
  end

  defp phone_number_present?(%User{phone_number: number}) when is_binary(number) do
    String.trim(number) != ""
  end

  defp phone_number_present?(_), do: false

  defp session_login(socket, %User{} = user, redirect_to \\ nil) do
    token = Accounts.generate_live_login_token(user)

    socket
    |> push_event("session-login", %{
      token: token,
      redirect_to: redirect_to,
      return_to: socket.assigns[:return_to]
    })
    |> assign(:session_login_sent, true)
  end

  defp email_code_changeset(attrs \\ %{}) do
    {%{}, %{email_verification_code: :string}}
    |> Ecto.Changeset.cast(attrs, [:email_verification_code])
    |> Ecto.Changeset.update_change(:email_verification_code, &normalize_code/1)
    |> Ecto.Changeset.validate_required([:email_verification_code])
    |> Ecto.Changeset.validate_format(:email_verification_code, ~r/^\d{6}$/,
      message: "must be a 6-digit code"
    )
  end

  defp normalize_code(value) when is_binary(value) do
    value
    |> String.replace(~r/[^0-9]/, "")
    |> String.slice(0, 6)
  end

  defp normalize_code(_), do: ""

  defp reset_email_code_state(socket) do
    socket
    |> assign(:email_code_attempts, 0)
    |> assign(:email_code_locked_until, nil)
  end

  defp maybe_unlock_email_code(socket) do
    case socket.assigns.email_code_locked_until do
      nil ->
        socket

      locked_until ->
        if email_code_lock_remaining(locked_until) == 0 do
          assign(socket, :email_code_locked_until, nil)
        else
          socket
        end
    end
  end

  defp increment_email_code_attempts(socket) do
    attempts = socket.assigns.email_code_attempts + 1

    if attempts >= @max_email_code_attempts do
      socket
      |> assign(:email_code_attempts, 0)
      |> assign(
        :email_code_locked_until,
        DateTime.add(DateTime.utc_now(), @email_code_lock_seconds)
      )
    else
      assign(socket, :email_code_attempts, attempts)
    end
  end

  defp email_code_locked?(locked_until) do
    email_code_lock_remaining(locked_until) > 0
  end

  defp email_code_lock_remaining(nil), do: 0

  defp email_code_lock_remaining(locked_until) do
    locked_until
    |> DateTime.diff(DateTime.utc_now(), :second)
    |> max(0)
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: "user")

    if changeset.valid? do
      assign(socket, form: form, check_errors: false)
    else
      assign(socket, form: form)
    end
  end
end
