defmodule YouCongressWeb.ReconsiderLive.PublicOpinionsComponent do
  use YouCongressWeb, :live_component

  alias YouCongress.Reconsiderations.PublicOpinions
  alias YouCongressWeb.ReconsiderLive.OpinionCount
  alias YouCongressWeb.SEO

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    ids = Enum.map(assigns.items, & &1.statement_id)

    {:ok,
     socket
     |> assign(:recent, PublicOpinions.recent_by_statement(assigns.reconsideration_id, ids))
     |> assign(
       :existing,
       PublicOpinions.existing_by_statement(Map.keys(assigns.responses), assigns.user)
     )
     |> assign_new(:feedback, fn -> %{} end)}
  end

  @impl true
  def handle_event("publish", %{"statement_id" => id, "comment" => content}, socket)
      when is_binary(id) and is_binary(content) do
    with {id, ""} <- Integer.parse(id),
         %{id: _} = response <- socket.assigns.responses[id] do
      previous = socket.assigns.existing[id]
      result = PublicOpinions.publish(socket.assigns.user, response, content, previous)
      {:noreply, publication_result(socket, id, result)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("publish", _params, socket), do: {:noreply, socket}

  def handle_event("delete", %{"statement-id" => id}, socket) when is_binary(id) do
    with {id, ""} <- Integer.parse(id),
         %{id: _} = response <- socket.assigns.responses[id] do
      result = PublicOpinions.delete(socket.assigns.user, response, socket.assigns.existing[id])
      {:noreply, deletion_result(socket, id, result)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("delete", _params, socket), do: {:noreply, socket}

  defp publication_result(socket, id, {:ok, _vote}) do
    socket
    |> reload_statement(id)
    |> feedback(id, :info, "Your public opinion has been saved.")
  end

  defp publication_result(socket, id, {:error, :opinion_changed}) do
    socket
    |> reload_statement(id)
    |> feedback(id, :error, "Your public opinion changed. Review it before publishing again.")
  end

  defp publication_result(socket, id, {:error, reason}) do
    message =
      case reason do
        :blank -> "Enter a comment before publishing."
        :rate_limited -> "Too many submissions. Please try again later."
        :not_submitted -> "This response has been removed. Reload the page to continue."
        %Ecto.Changeset{errors: [content: error]} -> "Comment #{translate_error(error)}."
        _ -> "Could not publish your opinion. Please reload and try again."
      end

    feedback(socket, id, :error, message)
  end

  defp deletion_result(socket, id, {:ok, _response}) do
    socket
    |> reload_statement(id)
    |> feedback(id, :info, "Your public opinion was deleted. Your after-vote is private.")
  end

  defp deletion_result(socket, id, {:error, reason})
       when reason in [:opinion_changed, :no_public_opinion] do
    socket
    |> reload_statement(id)
    |> feedback(id, :error, "Your public opinion changed. Review it before trying again.")
  end

  defp deletion_result(socket, id, {:error, _reason}) do
    feedback(
      socket,
      id,
      :error,
      "Could not delete your public opinion. Please reload and try again."
    )
  end

  defp feedback(socket, id, kind, message),
    do: update(socket, :feedback, &Map.put(&1, id, %{kind: kind, message: message}))

  defp reload_statement(socket, id) do
    existing = PublicOpinions.existing_by_statement([id], socket.assigns.user)
    recent = PublicOpinions.recent_by_statement(socket.assigns.reconsideration_id, [id])

    socket
    |> update(:existing, &Map.put(&1, id, existing[id]))
    |> update(:recent, &Map.put(&1, id, recent[id] || []))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="space-y-6">
      <section :if={map_size(@responses) > 0} id="reconsider-comment-forms" class="space-y-4">
        <h2 class="text-xl font-semibold text-gray-900">Share your opinion</h2>
        <form
          :for={item <- @items}
          :if={@responses[item.statement_id]}
          id={"publish-opinion-#{item.statement_id}"}
          phx-target={@myself}
          phx-submit="publish"
          class="space-y-3 rounded-xl border border-gray-200 bg-white p-5"
        >
          <% existing = @existing[item.statement_id] %>
          <% comment = PublicOpinions.editable_comment(existing) %>
          <% notice = @feedback[item.statement_id] %>
          <input type="hidden" name="statement_id" value={item.statement_id} />
          <div class="flex items-baseline justify-between gap-3">
            <label for={"comment-#{item.statement_id}"} class="font-semibold text-gray-900">
              {item.statement_title}
            </label>
            <OpinionCount.render count={item.statement.opinions_count} />
          </div>
          <p :if={existing} class="text-sm text-gray-700">
            Your current public vote is <strong>{answer_label(existing.answer)}</strong>.
          </p>
          <p id={"disclosure-#{item.statement_id}"} class="text-sm text-gray-700">
            Publishing will show your name, your after-vote
            (<strong>{answer_label(@responses[item.statement_id].after_answer)}</strong>), and your comment
            on YouCongress. Your before-vote stays private.
          </p>
          <textarea
            id={"comment-#{item.statement_id}"}
            name="comment"
            aria-describedby={"disclosure-#{item.statement_id}"}
            rows="3"
            required
            class="block w-full rounded-md border-gray-300"
          >{comment}</textarea>
          <div class="flex flex-wrap items-center gap-3">
            <.button type="submit">{if comment, do: "Update public opinion", else: "Publish comment"}</.button>
            <button
              :if={comment}
              type="button"
              phx-click="delete"
              phx-target={@myself}
              phx-value-statement-id={item.statement_id}
              data-confirm="Delete this public opinion? Your after-vote will stay saved privately."
              class="rounded-lg px-3 py-2 text-sm font-semibold text-red-700 hover:bg-red-50"
            >
              Delete public opinion
            </button>
          </div>
          <p
            :if={notice}
            role="status"
            class={if notice.kind == :error, do: "text-red-700", else: "text-green-700"}
          >
            {notice.message}
          </p>
        </form>
      </section>

      <section id="reconsider-public-opinions" class="space-y-4">
        <h2 class="text-xl font-semibold text-gray-900">Recent public opinions from participants</h2>
        <div :for={item <- @items} class="rounded-xl border border-gray-200 bg-white p-5">
          <h3 class="flex items-baseline justify-between gap-3 font-semibold">
            <.link
              navigate={~p"/p/#{item.statement.slug}?source=users"}
              class="text-indigo-700 hover:underline"
            >
              {item.statement_title}
            </.link>
            <OpinionCount.render count={item.statement.opinions_count} />
          </h3>
          <p :if={@recent[item.statement_id] in [nil, []]} class="mt-3 text-sm text-gray-600">
            No public opinions from participants yet.
          </p>
          <ul class="divide-y divide-gray-100">
            <li :for={vote <- @recent[item.statement_id] || []} class="py-3">
              <.link href={SEO.author_path(vote.author)} class="font-medium hover:underline">
                {vote.author.name}
              </.link>
              <span class="ml-2 text-sm text-gray-600">{answer_label(vote.answer)}</span>
              <p class="mt-1 whitespace-pre-wrap break-words text-gray-800">{vote.opinion.content}</p>
            </li>
          </ul>
        </div>
      </section>
    </div>
    """
  end

  defp answer_label(answer), do: answer |> to_string() |> String.capitalize()
end
