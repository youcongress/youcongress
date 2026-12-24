defmodule YouCongressWeb.GroupLive.MembershipComponent do
  use YouCongressWeb, :live_component
  alias YouCongress.Groups
  alias YouCongressWeb.ReturnTo

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(:error, nil)
     |> assign(:member, Groups.member?(assigns.current_user, assigns.group))}
  end

  @impl true
  def handle_event("join", _params, socket) do
    case Groups.join_group(socket.assigns.current_user, socket.assigns.group) do
      {:ok, _} ->
        {:noreply, assign(socket, member: true, error: nil)}

      {:error, _} ->
        {:noreply, assign(socket, :error, "Could not join this group. Please try again.")}
    end
  end

  def handle_event("leave", _params, socket) do
    case Groups.leave_group(socket.assigns.current_user, socket.assigns.group) do
      :ok ->
        {:noreply, assign(socket, member: false, error: nil)}

      {:error, _} ->
        {:noreply, assign(socket, :error, "Could not leave this group. Please try again.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="space-y-4 rounded-xl border border-gray-200 bg-white p-5">
      <.link navigate={~p"/groups/#{@group.slug}"} class="font-semibold text-indigo-700">
        {@group.name}
      </.link>
      <p :if={@error} role="alert" class="text-red-700">{@error}</p>
      <%= if @current_user do %>
        <p :if={@member}>{gettext("You are a member of this group.")}</p>
        <.button phx-click={if @member, do: "leave", else: "join"} phx-target={@myself}>
          {if @member, do: gettext("Leave group"), else: gettext("Join group")}
        </.button>
      <% else %>
        <p>
          <.link href={ReturnTo.log_in_path(nil, ~p"/groups/#{@group.slug}")}>Log in</.link>
          or <.link href={ReturnTo.sign_up_path(~p"/groups/#{@group.slug}")}>sign up</.link>
          to join this group.
        </p>
      <% end %>
    </section>
    """
  end
end
