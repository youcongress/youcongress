defmodule YouCongressWeb.AuthorLive.Show do
  use YouCongressWeb, :live_view

  alias YouCongress.Accounts
  alias YouCongress.Accounts.Permissions
  alias YouCongress.Authors
  alias YouCongress.Likes
  alias YouCongress.Opinions
  alias YouCongress.Track
  alias YouCongress.Votes
  alias YouCongressWeb.AuthorLive.FormComponent
  alias YouCongressWeb.StatementLive.VoteComponent
  alias YouCongressWeb.Tools.Tooltip
  alias YouCongressWeb.StatementLive.CastVoteComponent
  alias YouCongressWeb.Components.SwitchComponent
  alias YouCongress.Halls
  alias YouCongress.Tools.StringUtils
  alias YouCongressWeb.OpinionFeed
  alias YouCongressWeb.ReturnTo
  alias YouCongressWeb.SEO

  @impl true
  def mount(_params, session, socket) do
    socket =
      socket
      |> assign_current_user(session["user_token"])
      |> assign(:order_by_date, true)
      |> assign(:editing_opinion_id, nil)
      |> assign(:pending_guest_votes, %{})
      |> assign(:pending_vote_prompt, nil)
      |> assign(:vote_auth_return_to, nil)
      |> assign(:show_vote_auth_modal, false)

    if connected?(socket) do
      Track.event("View Author", socket.assigns.current_user)
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(params, url, socket) do
    order_by_date = socket.assigns.order_by_date
    hall_name = params["hall"]

    author = get_author!(params)

    votes = load_votes(author.id, order_by_date, hall_name)

    halls =
      votes
      |> Enum.flat_map(fn vote ->
        if vote.direct do
          Enum.map(vote.statement.halls, fn hall -> hall.name end)
        else
          []
        end
      end)
      |> Enum.frequencies()
      |> Enum.sort_by(fn {_name, count} -> count end, :desc)
      |> Enum.take(15)

    other_authors =
      halls
      |> Enum.map(fn {hall_name, _count} -> hall_name end)
      |> Halls.list_top_authors_for_halls(exclude_author_ids: [author.id], limit: 9)

    name = author.name || author.twitter_username || "Anonymous user"

    current_user = socket.assigns.current_user

    {:noreply,
     socket
     |> assign(:return_to, ReturnTo.from_url(url))
     |> assign_page_meta(socket.assigns.live_action, author, name, halls)
     |> assign(:author, author)
     |> assign(:has_public_lists, YouCongress.PeopleLists.has_public_lists?(author.id))
     |> assign(:has_public_reasons, YouCongress.Councils.Discovery.has_public_reasons?(author.id))
     |> assign(:votes, votes)
     |> assign(:halls, halls)
     |> assign(:other_authors, other_authors)
     |> assign(:hall_name, hall_name)
     |> assign(:regenerating_opinion_id, nil)
     |> assign(
       :current_user_votes_by_statement_id,
       get_current_user_votes_by_statement_id(current_user)
     )
     |> assign(:liked_opinion_ids, Likes.get_liked_opinion_ids(current_user))
     |> assign(:author_has_user?, Accounts.get_user_by_author_id(author.id) != nil)}
  end

  def get_current_user_votes_by_statement_id(nil), do: %{}

  def get_current_user_votes_by_statement_id(current_user) do
    [author_ids: [current_user.author_id]]
    |> Votes.list_votes()
    |> Enum.reduce(%{}, fn vote, acc -> Map.put(acc, vote.statement_id, vote) end)
  end

  defp get_author!(%{"id" => user_id}) do
    Authors.get_author!(user_id, include: [:country])
  end

  defp get_author!(%{"twitter_username" => twitter_username}) do
    [twitter_username: twitter_username]
    |> Authors.get_author_by!()
    |> Authors.preload([:country])
  end

  defp get_author!(%{"username" => username}) do
    [username: username]
    |> Authors.get_author_by!()
    |> Authors.preload([:country])
  end

  @impl true
  def handle_event("toggle-switch", _, socket) do
    %{assigns: %{order_by_date: order_by_date, author: author}} = socket
    order_by_date = !order_by_date

    socket =
      socket
      |> assign(:order_by_date, order_by_date)
      |> assign(:votes, load_votes(author.id, order_by_date, socket.assigns.hall_name))

    {:noreply, socket}
  end

  def handle_event("edit", %{"opinion_id" => opinion_id}, socket) do
    opinion = Opinions.get_opinion!(opinion_id)

    if owns_opinion?(socket, opinion) do
      {:noreply, assign(socket, :editing_opinion_id, opinion.id)}
    else
      {:noreply, put_flash(socket, :error, "You can only edit your own comments")}
    end
  end

  def handle_event("cancel-edit", _, socket) do
    {:noreply, assign(socket, :editing_opinion_id, nil)}
  end

  def handle_event(
        "update-opinion",
        %{"opinion_id" => opinion_id, "content" => content},
        socket
      ) do
    opinion = Opinions.get_opinion!(opinion_id)

    if owns_opinion?(socket, opinion) do
      case Opinions.update_opinion_from_user(opinion, %{content: content, twin: false},
             actor_user: socket.assigns.current_user
           ) do
        {:ok, _opinion} ->
          {:noreply,
           socket
           |> assign(:editing_opinion_id, nil)
           |> reload_votes()
           |> put_flash(:info, "Comment updated")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Error updating comment")}
      end
    else
      {:noreply, put_flash(socket, :error, "You can only edit your own comments")}
    end
  end

  def handle_event("delete-comment", %{"opinion_id" => opinion_id}, socket) do
    opinion = Opinions.get_opinion!(opinion_id)

    if owns_opinion?(socket, opinion) do
      case Votes.get_vote_by_opinion_id(opinion.id) do
        nil -> :ok
        vote -> Votes.update_vote(vote, %{opinion_id: nil})
      end

      {_count, nil} = Opinions.delete_opinion_and_descendants(opinion)

      {:noreply,
       socket
       |> assign(:editing_opinion_id, nil)
       |> reload_votes()
       |> put_flash(:info, "Comment deleted")}
    else
      {:noreply, put_flash(socket, :error, "You can only delete your own comments")}
    end
  end

  def handle_event("close-vote-auth-modal", _, socket) do
    socket =
      socket
      |> assign(:show_vote_auth_modal, false)
      |> assign(:pending_vote_prompt, nil)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:put_flash, kind, msg}, socket) do
    socket =
      socket
      |> clear_flash()
      |> put_flash(kind, msg)

    {:noreply, socket}
  end

  def handle_info({:require_auth_to_vote, payload}, socket) do
    {:noreply, record_guest_vote(socket, payload)}
  end

  @impl true
  def handle_info(_, socket), do: {:noreply, socket}

  defdelegate author_path(author), to: SEO

  defp owns_opinion?(%{assigns: %{current_user: current_user}}, opinion) do
    current_user && current_user.author_id == opinion.author_id
  end

  defp reload_votes(socket) do
    %{author: author, order_by_date: order_by_date, hall_name: hall_name} = socket.assigns
    assign(socket, :votes, load_votes(author.id, order_by_date, hall_name))
  end

  defp editing_opinion_for_vote(_vote, nil), do: nil

  defp editing_opinion_for_vote(vote, opinion_id) do
    [vote.opinion | Map.get(vote, :alternate_opinions, [])]
    |> Enum.reject(&is_nil/1)
    |> Enum.find(&(&1.id == opinion_id))
  end

  # Question-format title/description so author pages rank for
  # "what does {name} say about {topic}" queries. Authors without a real
  # name are thin pages and get noindex instead.
  defp assign_page_meta(socket, :show, author, name, halls) do
    canonical_url = SEO.author_url(author)
    rss_url = canonical_url <> "/rss"

    socket
    |> assign(:canonical_url, canonical_url)
    |> assign(rss_url: rss_url, rss_added_url: OpinionFeed.added_url(rss_url))
    |> assign(:og_type, "profile")
    |> assign(:page_image, url(~p"/images/social-author.png"))
    |> assign(:page_image_alt, "Sourced quotes and positions from #{name} on YouCongress")
    |> assign(:page_image_width, 1730)
    |> assign(:page_image_height, 909)
    |> then(fn socket ->
      if author.name do
        socket
        |> assign(:page_title, SEO.author_title(name, halls))
        |> assign(:skip_page_suffix, true)
        |> assign(:page_description, SEO.author_description(name, halls))
      else
        socket
        |> assign(:page_title, name)
        |> assign(:page_description, "Delegate to #{name} to vote on your behalf.")
        |> assign(:noindex, true)
      end
    end)
  end

  defp assign_page_meta(socket, :edit, _author, name, _halls) do
    assign(socket, :page_title, "Edit Author #{name}")
  end

  defp load_votes(author_id, false, nil) do
    args = [
      author_ids: [author_id],
      order_by_strong_opinions_first: true,
      preload: [:opinion, statement: [:halls]],
      without_opinion: false
    ]

    args
    |> Votes.list_votes()
    |> Votes.with_alternate_sourced_opinions()
  end

  defp load_votes(author_id, false, hall_name) do
    case Halls.get_by_name(hall_name, preload: [:statements]) do
      nil ->
        load_votes(author_id, false, nil)

      hall ->
        statement_ids = Enum.map(hall.statements, fn statement -> statement.id end)

        args = [
          author_ids: [author_id],
          order_by_strong_opinions_first: true,
          preload: [:opinion, statement: [:halls]],
          statement_ids: statement_ids,
          without_opinion: false
        ]

        args
        |> Votes.list_votes()
        |> Votes.with_alternate_sourced_opinions()
    end
  end

  defp load_votes(author_id, true, nil) do
    args = [
      author_ids: [author_id],
      order_by_recent_opinions_first: true,
      preload: [:opinion, statement: [:halls]],
      without_opinion: false
    ]

    args
    |> Votes.list_votes()
    |> Votes.with_alternate_sourced_opinions()
  end

  defp load_votes(author_id, true, hall_name) do
    case Halls.get_by_name(hall_name, preload: [:statements]) do
      nil ->
        load_votes(author_id, true, nil)

      hall ->
        statement_ids = Enum.map(hall.statements, fn statement -> statement.id end)

        args = [
          author_ids: [author_id],
          order_by_recent_opinions_first: true,
          preload: [:opinion, statement: [:halls]],
          statement_ids: statement_ids,
          without_opinion: false
        ]

        args
        |> Votes.list_votes()
        |> Votes.with_alternate_sourced_opinions()
    end
  end
end
