defmodule YouCongressWeb.ReconsiderLive.PublicOpinionsComponent do
  use YouCongressWeb, :live_component

  alias YouCongress.Reconsiderations.PublicOpinions
  alias YouCongressWeb.ReconsiderLive.OpinionCount
  alias YouCongressWeb.SEO

  @impl true
  def update(assigns, socket) do
    statement_ids = Enum.map(assigns.items, & &1.statement_id)
    recent = PublicOpinions.recent_by_statement(assigns.reconsideration_id, statement_ids)

    {:ok, assign(socket, id: assigns.id, items: assigns.items, recent: recent)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <section id="reconsider-public-opinions" class="space-y-4">
        <h2 class="text-xl font-semibold text-gray-900">
          {gettext("Recent public opinions from participants")}
        </h2>
        <div :for={item <- @items} class="rounded-xl border border-gray-200 bg-white p-5">
          <h3 class="flex items-baseline justify-between gap-3 font-semibold">
            <.link
              navigate={~p"/p/#{item.statement.slug}?source=users"}
              class="text-indigo-700 hover:underline"
            >
              {Gettext.dgettext(YouCongressWeb.Gettext, "statements", item.statement_title)}
            </.link>
            <OpinionCount.render count={item.statement.opinions_count} />
          </h3>
          <p :if={@recent[item.statement_id] in [nil, []]} class="mt-3 text-sm text-gray-600">
            {gettext("No public opinions from participants yet.")}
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

  defp answer_label(answer),
    do: Gettext.gettext(YouCongressWeb.Gettext, String.capitalize(to_string(answer)))
end
