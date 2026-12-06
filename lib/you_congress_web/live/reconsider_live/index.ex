defmodule YouCongressWeb.ReconsiderLive.Index do
  use YouCongressWeb, :live_view

  alias YouCongress.Accounts
  alias YouCongress.Groups
  alias YouCongress.Reconsiderations

  @impl true
  def mount(_params, _session, socket) do
    admin = Accounts.admin?(socket.assigns.current_user)

    {:ok,
     assign(socket,
       admin: admin,
       page_title: if(admin, do: "All reconsider pages", else: "My reconsider pages"),
       groups: if(admin, do: Groups.list_groups(), else: [])
     )}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, load_page(socket, params["page"])}
  end

  @impl true
  def handle_event("save-group", _params, %{assigns: %{admin: false}} = socket) do
    {:noreply, put_flash(socket, :error, "Only admins can change a page's group.")}
  end

  def handle_event(
        "save-group",
        %{"reconsideration_id" => id, "group_link" => %{"group_id" => group_id}},
        socket
      ) do
    case Reconsiderations.update_group(socket.assigns.current_user, id, group_id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_page(socket.assigns.list.page)
         |> put_flash(:info, "Group updated.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, group_error(socket, id, group_id, "Choose an existing group or No group.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "This reconsider page could not be found.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Only admins can change a page's group.")}
    end
  end

  defp load_page(socket, page) do
    list = Reconsiderations.list_created_reconsiderations(socket.assigns.current_user, page)
    forms = Map.new(list.records, &{to_string(&1.id), group_form(&1.group_id)})
    assign(socket, list: list, group_forms: forms, group_errors: %{})
  end

  defp group_form(group_id), do: to_form(%{"group_id" => group_id || ""}, as: :group_link)

  defp group_error(socket, id, group_id, message) do
    socket
    |> update(:group_forms, &Map.put(&1, id, group_form(group_id)))
    |> update(:group_errors, &Map.put(&1, id, message))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-4xl space-y-6 px-4 py-10">
      <div class="flex flex-wrap items-center justify-between gap-4">
        <h1 class="text-3xl font-bold">{@page_title}</h1>
        <div class="flex gap-4">
          <.link :if={@admin} href={~p"/groups/new"} class="font-semibold text-indigo-700">
            Create a group
          </.link>
          <.link href={~p"/reconsider/new"} class="font-semibold text-indigo-700">
            Create a Reconsider page
          </.link>
        </div>
      </div>
      <p :if={@list.total == 0} id="reconsider-list-empty" class="text-gray-600">
        {if @admin,
          do: "No reconsider pages have been created yet.",
          else: "You haven't created any reconsider pages yet."}
      </p>
      <div id="reconsider-list" class="space-y-4">
        <article
          :for={reconsideration <- @list.records}
          id={"reconsideration-#{reconsideration.id}"}
          class="space-y-3 rounded-xl border border-gray-200 bg-white p-5"
        >
          <h2 class="text-xl font-semibold">
            <.link
              :if={reconsideration.published && reconsideration.creator.username}
              href={~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}"}
              class="text-indigo-700"
            >
              {reconsideration.title}
            </.link>
            <span :if={!reconsideration.published || !reconsideration.creator.username}>
              {reconsideration.title}
            </span>
          </h2>
          <p class="text-sm text-gray-600">
            <time datetime={NaiveDateTime.to_iso8601(reconsideration.inserted_at)}>
              {Calendar.strftime(reconsideration.inserted_at, "%b %d, %Y")}
            </time>
            · {if reconsideration.published, do: "Published", else: "Unpublished"}
          </p>
          <p :if={@admin} class="text-sm text-gray-600">
            Created by {reconsideration.creator.name || reconsideration.creator.username ||
              "Unknown creator"}
            <span :if={reconsideration.creator.username}>(@{reconsideration.creator.username})</span>
          </p>
          <p class="text-sm">
            Group:
            <.link
              :if={reconsideration.group}
              href={~p"/groups/#{reconsideration.group.slug}"}
              class="text-indigo-700"
            >
              {reconsideration.group.name}
            </.link>
            <span :if={!reconsideration.group}>No group</span>
          </p>
          <.form
            :if={@admin}
            for={@group_forms[to_string(reconsideration.id)]}
            id={"group-link-#{reconsideration.id}"}
            phx-submit="save-group"
            class="flex flex-wrap items-end gap-3"
          >
            <input type="hidden" name="reconsideration_id" value={reconsideration.id} />
            <.input
              field={@group_forms[to_string(reconsideration.id)][:group_id]}
              id={"group-select-#{reconsideration.id}"}
              type="select"
              label="Group"
              options={[{"No group", ""} | Enum.map(@groups, &{&1.name, &1.id})]}
            />
            <.button>Save</.button>
          </.form>
          <p :if={@group_errors[to_string(reconsideration.id)]} role="alert" class="text-red-700">
            {@group_errors[to_string(reconsideration.id)]}
          </p>
        </article>
      </div>
      <nav :if={@list.total_pages > 1} aria-label="Reconsider pages" class="flex items-center gap-4">
        <.link :if={@list.page > 1} patch={~p"/reconsider/list?#{%{page: @list.page - 1}}"}>
          Previous
        </.link>
        <span>Page {@list.page} of {@list.total_pages}</span>
        <.link
          :if={@list.page < @list.total_pages}
          patch={~p"/reconsider/list?#{%{page: @list.page + 1}}"}
        >
          Next
        </.link>
      </nav>
    </div>
    """
  end
end
