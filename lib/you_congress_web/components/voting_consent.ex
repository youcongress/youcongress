defmodule YouCongressWeb.Components.VotingConsent do
  @moduledoc """
  The optional, explicit consent step before private voting is enabled.
  """
  use YouCongressWeb, :html
  alias YouCongress.Privacy.VotingConsent
  alias YouCongressWeb.Components.LoginButtons
  alias YouCongressWeb.ReturnTo

  attr :current_user, :any, required: true
  attr :return_to, :string, default: "/"
  attr :error, :string, default: nil

  def prompt(assigns) do
    assigns = assign(assigns, :decline_to, ReturnTo.without_voting(assigns.return_to))

    ~H"""
    <div id="enable-voting-prompt" class="space-y-4">
      <h1 id="voting-consent-modal-title" class="text-xl font-semibold text-gray-900">
        {gettext("Enable voting")}
      </h1>
      <%= if @current_user do %>
        <.form for={%{}} action={~p"/account/voting"} id="voting-consent-form" class="space-y-4">
          <input type="hidden" name="return_to" value={@return_to} />
          <.choice required />
          <p :if={@error} role="alert" class="text-sm text-red-600">{@error}</p>
          <div class="flex items-center gap-4">
            <.button>{gettext("Enable voting")}</.button>
            <.link href={@decline_to} class="text-sm text-gray-600 underline">{gettext("Not now")}</.link>
          </div>
        </.form>
      <% else %>
        <p id="voting-consent-modal-description" class="text-sm text-gray-600">
          Log in or sign up, then choose whether to enable voting. No vote has been recorded.
        </p>
        <LoginButtons.render return_to={~p"/account/voting?#{%{return_to: @return_to}}"} />
        <.link
          href={ReturnTo.sign_up_path(~p"/account/voting?#{%{return_to: @return_to}}")}
          class="inline-block text-sm text-indigo-700 underline"
        >Create an account</.link>
        <.link href={@decline_to} class="ml-4 text-sm text-gray-600 underline">{gettext("Not now")}</.link>
      <% end %>
    </div>
    """
  end

  attr :required, :boolean, default: false

  def choice(assigns) do
    ~H"""
    <input type="hidden" name="version" value={VotingConsent.version()} />
    <label class="flex items-start gap-3 text-sm text-gray-700">
      <input
        id="voting-consent-checkbox"
        type="checkbox"
        name="consent"
        value="true"
        required={@required}
        class="mt-1 h-4 w-4 shrink-0 rounded border-gray-300 text-indigo-600"
      />
      <span>{Gettext.gettext(YouCongressWeb.Gettext, VotingConsent.statement())}</span>
    </label>
    <p id="voting-consent-modal-description" class="text-sm text-gray-600">
      {gettext("Hector Perez Arenas runs YouCongress.")}
      <.link href={~p"/privacy-policy"} target="_blank" rel="noopener noreferrer" class="underline">
        {gettext("Privacy policy")}
      </.link>
    </p>
    """
  end
end
