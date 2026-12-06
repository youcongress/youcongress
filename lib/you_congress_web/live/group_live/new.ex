defmodule YouCongressWeb.GroupLive.New do
  use YouCongressWeb, :live_view
  alias YouCongress.Groups
  alias YouCongress.Groups.Group

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket, page_title: "Create a group", form: to_form(Groups.change_group(%Group{})))}
  end

  @impl true
  def handle_event("save", %{"group" => params}, socket) do
    case Groups.create_group(socket.assigns.current_user, params) do
      {:ok, group} ->
        {:noreply, push_navigate(socket, to: ~p"/groups/#{group.slug}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Only admins can create groups.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-xl space-y-6 px-4 py-10">
      <h1 class="text-3xl font-bold">Create a group</h1>
      <.simple_form for={@form} id="group-form" phx-submit="save">
        <.input field={@form[:name]} label="Name" required />
        <.input field={@form[:slug]} label="Slug" required />
        <:actions><.button>Create group</.button></:actions>
      </.simple_form>
    </div>
    """
  end
end
