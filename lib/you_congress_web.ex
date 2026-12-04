defmodule YouCongressWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use YouCongressWeb, :controller
      use YouCongressWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths, do: ~w(assets fonts images favicon.ico robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [:html, :json],
        layouts: [html: YouCongressWeb.Layouts]

      import Plug.Conn
      use Gettext, backend: YouCongressWeb.Gettext

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView,
        layout: {YouCongressWeb.Layouts, :app}

      on_mount {YouCongressWeb.UserAuth, :refresh_current_user}
      on_mount {YouCongressWeb.VotingConsentHook, :default}

      unquote(html_helpers())

      import YouCongressWeb.LiveHelpers, only: [assign_current_user: 2, record_guest_vote: 2]
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components and translation
      import YouCongressWeb.CoreComponents
      import YouCongressWeb.Components.McpPromptExamples
      import YouCongressWeb.Components.VerificationHistory
      import YouCongressWeb.Components.VoteAuthModal
      use Gettext, backend: YouCongressWeb.Gettext
      import YouCongressWeb.SEOComponents

      # Shortcut for generating JS commands
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: YouCongressWeb.Endpoint,
        router: YouCongressWeb.Router,
        statics: YouCongressWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
