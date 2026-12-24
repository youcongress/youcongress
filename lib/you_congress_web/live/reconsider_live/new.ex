defmodule YouCongressWeb.ReconsiderLive.New do
  use YouCongressWeb, :live_view

  alias YouCongress.Reconsiderations
  alias YouCongress.Reconsiderations.Reconsideration
  alias YouCongress.Statements

  @search_limit 8
  @minimum_query_length 2
  @maximum_statements 3

  @impl true
  def mount(_params, session, socket) do
    socket = assign_current_user(socket, session["user_token"])

    if is_nil(socket.assigns.current_user.author.username) do
      {:ok,
       socket
       |> put_flash(:error, "Choose a YouCongress username before creating a Reconsider page.")
       |> redirect(to: ~p"/settings?#{%{return_to: "/reconsider/new"}}")}
    else
      mount_form(socket)
    end
  end

  defp mount_form(socket) do
    form =
      to_form(
        %{
          "group_id" => "",
          "title" => "",
          "description" => "",
          "content_url" => "",
          "content_type" => "article",
          "hide_creator_attribution" => false,
          "statement_refs" => "",
          "delegate_refs" => ""
        },
        as: :reconsideration
      )

    {:ok,
     socket
     |> assign(:page_title, "Create a Reconsider page")
     |> assign(:maximum_statements, @maximum_statements)
     |> assign(:can_link_group, YouCongress.Accounts.admin?(socket.assigns.current_user))
     |> assign(
       :groups,
       if(YouCongress.Accounts.admin?(socket.assigns.current_user),
         do: YouCongress.Groups.list_groups(),
         else: []
       )
     )
     |> assign(:form, form)
     |> assign(:error_message, nil)
     |> assign(:selected_statements, [])
     |> assign(:statement_query, "")
     |> assign(:statement_results, [])
     |> assign(:statement_selected_index, 0)}
  end

  @impl true
  def handle_event("search-statements", %{"statement_search" => query}, socket) do
    results =
      if searchable?(query) and length(socket.assigns.selected_statements) < @maximum_statements do
        selected_ids = Enum.map(socket.assigns.selected_statements, & &1.id)

        Statements.list_statements(
          search: String.trim(query),
          exclude_ids: selected_ids,
          order: :opinion_likes_count_desc,
          limit: @search_limit
        )
      else
        []
      end

    {:noreply,
     socket
     |> assign(:statement_query, query)
     |> assign(:statement_results, results)
     |> assign(:statement_selected_index, 0)}
  end

  def handle_event("add-statement", %{"id" => id}, socket) do
    with true <- length(socket.assigns.selected_statements) < @maximum_statements,
         {:ok, id} <- parse_id(id),
         statement when not is_nil(statement) <-
           Enum.find(socket.assigns.statement_results, &(&1.id == id)) do
      {:noreply, select_statement(socket, statement)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("statement-keydown", %{"key" => "ArrowDown"}, socket) do
    {:noreply,
     update_selected_index(
       socket,
       :statement_selected_index,
       socket.assigns.statement_results,
       1
     )}
  end

  def handle_event("statement-keydown", %{"key" => "ArrowUp"}, socket) do
    {:noreply,
     update_selected_index(
       socket,
       :statement_selected_index,
       socket.assigns.statement_results,
       -1
     )}
  end

  def handle_event("statement-keydown", %{"key" => "Enter"}, socket) do
    case active_result(socket.assigns.statement_results, socket.assigns.statement_selected_index) do
      nil -> {:noreply, socket}
      statement -> {:noreply, select_statement(socket, statement)}
    end
  end

  def handle_event("statement-keydown", %{"key" => "Escape"}, socket) do
    {:noreply, assign(socket, :statement_results, [])}
  end

  def handle_event("statement-keydown", _params, socket), do: {:noreply, socket}

  def handle_event("remove-statement", %{"id" => id}, socket) do
    case parse_id(id) do
      {:ok, id} ->
        {:noreply,
         update(socket, :selected_statements, &Enum.reject(&1, fn item -> item.id == id end))}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("change-text", %{"reconsideration" => params}, socket) do
    form = socket.assigns.form
    changes = Map.take(params, ~w(title description))

    errors =
      Enum.reject(form.errors, fn {field, _} -> Map.has_key?(changes, to_string(field)) end)

    form = to_form(Map.merge(form.params, changes), as: :reconsideration, errors: errors)
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save", %{"reconsideration" => params}, socket) do
    params =
      params
      |> Map.put("statement_refs", selected_statement_refs(socket))
      |> Map.put("delegate_refs", "")

    case Reconsiderations.create_from_refs(socket.assigns.current_user, params) do
      {:ok, reconsideration} ->
        {:noreply,
         socket
         |> push_navigate(
           to: ~p"/@#{socket.assigns.current_user.author.username}/r/#{reconsideration.slug}"
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(params, as: :reconsideration, errors: changeset.errors))
         |> assign(:error_message, form_error(changeset))}

      {:error, message} when is_binary(message) ->
        {:noreply,
         socket
         |> assign(:form, to_form(params, as: :reconsideration))
         |> assign(:error_message, message)}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:form, to_form(params, as: :reconsideration))
         |> assign(:error_message, "We could not create this page. Please try again.")}
    end
  end

  defp form_error(changeset) do
    cond do
      changeset.errors[:slug] ->
        "We couldn't create a page URL from this title. Please try another title."

      changeset.errors[:creator_id] ->
        "We couldn't find your creator account. Please sign in again."

      not match?(%Reconsideration{}, changeset.data) ->
        "Please check the selected statements."

      true ->
        nil
    end
  end

  defp searchable?(query), do: String.length(String.trim(query)) >= @minimum_query_length

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> {:ok, id}
      _ -> :error
    end
  end

  defp parse_id(_id), do: :error

  defp select_statement(socket, statement) do
    socket
    |> update(:selected_statements, &(&1 ++ [statement]))
    |> assign(:statement_query, "")
    |> assign(:statement_results, [])
    |> assign(:statement_selected_index, 0)
    |> assign(:error_message, nil)
    |> push_event("clear-autocomplete", %{id: "statement-search"})
  end

  defp update_selected_index(socket, key, [], _change), do: assign(socket, key, 0)

  defp update_selected_index(socket, key, results, change) do
    current_index = Map.fetch!(socket.assigns, key)
    next_index = (current_index + change) |> max(0) |> min(length(results) - 1)
    assign(socket, key, next_index)
  end

  defp active_result(results, index), do: Enum.at(results, index)

  defp active_option_id(prefix, results, index) do
    case active_result(results, index) do
      nil -> nil
      result -> "#{prefix}-#{result.id}"
    end
  end

  defp selected_statement_refs(socket) do
    Enum.map_join(socket.assigns.selected_statements, "\n", &to_string(&1.id))
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :type, :string, required: true
  attr :label, :string, required: true
  attr :rest, :global, include: ~w(placeholder required)

  defp counted_input(assigns) do
    # Match the Unicode code points counted by Ecto's validate_length/3.
    count = (assigns.field.value || "") |> String.to_charlist() |> length()

    assigns =
      assigns
      |> assign(:count, count)
      |> assign(:limit, Reconsideration.character_limit(assigns.field.field))
      |> assign(:count_id, "#{assigns.field.field}-count")

    ~H"""
    <div>
      <.input
        field={@field}
        type={@type}
        label={"#{@label} (maximum #{@limit} characters)"}
        phx-change="change-text"
        phx-debounce="150"
        aria-describedby={@count_id}
        {@rest}
      />
      <p
        id={@count_id}
        class={[
          "mt-1 text-right text-xs",
          if(@count > @limit, do: "font-semibold text-red-700", else: "text-gray-500")
        ]}
      >
        {@count} / {@limit}
      </p>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-2xl px-4 py-8 sm:px-6">
      <div class="mb-8">
        <h1 class="text-3xl font-bold tracking-tight text-gray-900">Create a Reconsider page</h1>
        <p class="mt-3 text-gray-600">
          Ask your audience what they believed before your article or video and what they believe now.
        </p>
      </div>

      <.simple_form for={@form} id="new-reconsider-form" phx-submit="save">
        <div
          :if={@error_message}
          role="alert"
          class="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-700"
        >
          {@error_message}
        </div>

        <.input
          :if={@can_link_group}
          field={@form[:group_id]}
          type="select"
          label="Group"
          options={[{"No group", ""} | Enum.map(@groups, &{&1.name, &1.id})]}
        />
        <.counted_input field={@form[:title]} type="text" label="Title" required />
        <.counted_input
          field={@form[:description]}
          type="textarea"
          label="Short description"
          placeholder="What should viewers consider?"
        />
        <.input
          field={@form[:content_url]}
          type="url"
          label="Article or video URL"
          placeholder="https://..."
          required
        />
        <.input
          field={@form[:content_type]}
          type="select"
          label="Content type"
          options={[{"Article", "article"}, {"Video", "video"}]}
          required
        />
        <.input
          field={@form[:hide_creator_attribution]}
          type="checkbox"
          label="Hide creator attribution"
        />
        <div id="statement-picker" class="space-y-3">
          <label for="statement-search" class="block text-sm font-semibold leading-6 text-zinc-800">
            YouCongress statements (1–3)
          </label>

          <div :if={@selected_statements != []} id="selected-statements" class="space-y-2">
            <div
              :for={statement <- @selected_statements}
              id={"selected-statement-#{statement.id}"}
              class="flex items-start justify-between gap-3 rounded-lg border border-indigo-200 bg-indigo-50 px-3 py-2"
            >
              <span class="text-sm text-gray-900">{statement.title}</span>
              <button
                type="button"
                phx-click="remove-statement"
                phx-value-id={statement.id}
                aria-label={"Remove #{statement.title}"}
                class="shrink-0 text-lg leading-5 text-indigo-700 hover:text-indigo-900"
              >
                ×
              </button>
            </div>
          </div>

          <div :if={length(@selected_statements) < @maximum_statements} class="relative">
            <input
              id="statement-search"
              name="statement_search"
              type="search"
              value={@statement_query}
              placeholder="Start typing a statement…"
              autocomplete="off"
              role="combobox"
              aria-autocomplete="list"
              aria-controls="statement-results"
              aria-expanded={to_string(@statement_results != [])}
              aria-activedescendant={
                active_option_id(
                  "statement-result",
                  @statement_results,
                  @statement_selected_index
                )
              }
              phx-change="search-statements"
              phx-keydown="statement-keydown"
              phx-debounce="250"
              onkeydown="if(['ArrowDown','ArrowUp','Enter','Escape'].includes(event.key)) event.preventDefault()"
              class="block w-full rounded-lg border-0 px-3 py-2 text-zinc-900 shadow-sm ring-1 ring-inset ring-zinc-300 placeholder:text-zinc-400 focus:ring-2 focus:ring-inset focus:ring-indigo-600 sm:text-sm sm:leading-6"
            />

            <div
              :if={@statement_results != []}
              id="statement-results"
              role="listbox"
              class="absolute z-20 mt-1 max-h-64 w-full overflow-y-auto rounded-lg border border-gray-200 bg-white p-1 shadow-lg"
            >
              <button
                :for={{statement, index} <- Enum.with_index(@statement_results)}
                id={"statement-result-#{statement.id}"}
                type="button"
                role="option"
                aria-selected={to_string(index == @statement_selected_index)}
                phx-click="add-statement"
                phx-value-id={statement.id}
                class={[
                  "block w-full rounded-md px-3 py-2 text-left text-sm text-gray-900 hover:bg-indigo-50 focus:bg-indigo-50 focus:outline-none",
                  index == @statement_selected_index && "bg-indigo-50"
                ]}
              >
                {statement.title}
              </button>
            </div>
          </div>

          <p
            :if={length(@selected_statements) == @maximum_statements}
            class="text-xs font-medium text-indigo-700"
          >
            You have selected the maximum of three statements.
          </p>
          <p
            :if={
              searchable?(@statement_query) && @statement_results == [] &&
                length(@selected_statements) < @maximum_statements
            }
            id="no-statement-results"
            class="text-xs text-gray-500"
          >
            No matching statements found.
          </p>
          <p class="text-xs text-gray-500">
            Type at least two characters, then select a statement. You can add up to three.
          </p>
        </div>

        <:actions>
          <.button phx-disable-with="Creating…">Create Reconsider page</.button>
          <span class="text-sm text-gray-500">
            or
            <.link
              id="reconsider-back"
              href={~p"/reconsider"}
              class="font-semibold text-indigo-600 hover:text-indigo-500 hover:underline"
            >
              back
            </.link>
          </span>
        </:actions>
      </.simple_form>
    </div>
    """
  end
end
