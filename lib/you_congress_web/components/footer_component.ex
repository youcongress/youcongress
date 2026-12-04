defmodule YouCongressWeb.Components.FooterComponent do
  @moduledoc """
  The footer component.
  """

  use YouCongressWeb, :html

  attr :current_user, :any, default: nil

  def footer(assigns) do
    ~H"""
    <footer class="text-center pb-10 text-sm">
      <.link href={~p"/terms"}>Terms</.link>
      · <.link href={~p"/privacy-policy"}>Privacy</.link>
      · <.link href={~p"/moloch"}>Understanding Moloch</.link>
      · <.link href="mailto:hello@youcongress.org" target="_blank">Contact</.link>
    </footer>
    """
  end
end
