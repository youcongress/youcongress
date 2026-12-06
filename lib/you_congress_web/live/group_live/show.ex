defmodule YouCongressWeb.GroupLive.Show do
  use YouCongressWeb, :live_view
  alias YouCongress.Groups

  @impl true
  def mount(%{"slug" => slug}, session, socket) do
    group = Groups.get_group_by_slug!(slug)

    {:ok,
     socket
     |> assign_current_user(session["user_token"])
     |> assign(group: group, page_title: group.name)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-xl space-y-6 px-4 py-10">
      <h1 class="text-3xl font-bold">{@group.name}</h1>
      <.live_component
        module={YouCongressWeb.GroupLive.MembershipComponent}
        id="group-membership"
        group={@group}
        current_user={@current_user}
      />
      <.link :if={YouCongress.Accounts.admin?(@current_user)} navigate={~p"/groups/new"}>
        Create a group
      </.link>
    </div>
    """
  end
end
