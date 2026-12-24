defmodule YouCongressWeb.ReconsiderLive.OpinionCount do
  @moduledoc false

  use YouCongressWeb, :html

  attr :count, :integer, required: true

  def render(assigns) do
    ~H"""
    <span class="shrink-0 whitespace-nowrap text-right text-sm font-normal text-gray-500">
      ({@count} {if @count == 1, do: gettext("opinion"), else: gettext("opinions")})
    </span>
    """
  end
end
