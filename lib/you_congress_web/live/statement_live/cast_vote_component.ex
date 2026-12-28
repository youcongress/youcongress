defmodule YouCongressWeb.StatementLive.CastVoteComponent do
  use YouCongressWeb, :live_component

  require Logger

  alias YouCongress.Votes
  alias YouCongress.Votes.VoteFrequencies
  alias YouCongress.Track
  alias YouCongressWeb.StatementLive.CastVoteComponent
  alias YouCongressWeb.StatementLive.ResultsComponent
  alias YouCongressWeb.StatementLive.Index.OpinateComponent
  alias YouCongressWeb.Components.LoginButtons
  @impl true
  def render(assigns) do
    ~H"""
    <div class="md:ml-0">
      <div class="flex space-x-2">
        <CastVoteComponent.button
          answer={:for}
          consent_required={!YouCongress.Privacy.VotingConsent.accepted?(@current_user)}
          statement={@statement}
          user_vote_answer={if @current_user_vote, do: @current_user_vote.answer}
          myself={@myself}
          button_id_prefix={@id}
        />
        <CastVoteComponent.button
          answer={:abstain}
          consent_required={!YouCongress.Privacy.VotingConsent.accepted?(@current_user)}
          statement={@statement}
          user_vote_answer={if @current_user_vote, do: @current_user_vote.answer}
          myself={@myself}
          button_id_prefix={@id}
        />
        <CastVoteComponent.button
          answer={:against}
          consent_required={!YouCongress.Privacy.VotingConsent.accepted?(@current_user)}
          statement={@statement}
          user_vote_answer={if @current_user_vote, do: @current_user_vote.answer}
          myself={@myself}
          button_id_prefix={@id}
        />

        <.clear_vote_button
          current_user_vote={@current_user_vote}
          myself={@myself}
          class="pt-3 pl-1 hidden md:block text-xs"
        />
      </div>
      <.clear_vote_button
        current_user_vote={@current_user_vote}
        myself={@myself}
        class="text-xs md:hidden"
      />
      <%= if @display_results do %>
        <ResultsComponent.horizontal_bar
          id={"#{@id}-results"}
          statement_id={@statement.id}
          total_votes={@total_votes}
          vote_frequencies={@vote_frequencies}
          country_vote_frequencies={@country_vote_frequencies}
          show_country_results={@show_country_results}
          country_results_filters={@country_results_filters}
          country_results_target={@myself}
        />

        <div :if={@page == :statements_index && @current_user} class="pt-4">
          <.live_component
            module={OpinateComponent}
            id={@id}
            statement={@statement}
            opinion={@current_user_opinion}
            vote={@current_user_vote}
            current_user={@current_user}
          />
        </div>

        <LoginButtons.render :if={!@current_user} class="pt-4" />
      <% end %>
    </div>
    """
  end

  @impl true
  def update(assigns, socket) do
    # Track if user voted in this session (set by handle_event)
    voted_this_session = socket.assigns[:voted_this_session] || false

    # Preserve the component's internal vote state if user voted this session
    current_vote_internal = socket.assigns[:current_user_vote]

    socket =
      socket
      |> assign(assigns)
      |> assign_country_result_defaults()

    # Preserve the voted_this_session flag and internal vote state
    socket =
      if voted_this_session do
        socket
        |> assign(:voted_this_session, true)
        |> assign(:current_user_vote, current_vote_internal)
      else
        socket
      end

    # Show results if user voted in this session or the caller asks for them.
    if voted_this_session || socket.assigns.display_results do
      {:ok, maybe_assign_results_variables(socket)}
    else
      {:ok, socket}
    end
  end

  attr :answer, :atom, required: true
  attr :statement, :map, required: true
  attr :label1, :string
  attr :label2, :string
  attr :user_vote_answer, :atom
  attr :myself, :string, required: true

  attr :button_id_prefix, :string, required: true
  attr :consent_required, :boolean, default: false

  def button(assigns) do
    ~H"""
    <div>
      <button
        id={"#{@button_id_prefix}-vote-#{@answer}"}
        phx-click={if @consent_required, do: "open-voting-consent", else: "vote"}
        phx-value-response={if !@consent_required, do: @answer}
        phx-target={if !@consent_required, do: @myself}
        class={"rounded-lg bg-#{ResultsComponent.response_color(@answer)}-700 h-10 w-16 flex md:p-4 flex-col justify-center items-center p-1 text-xs font-semibold text-white shadow-sm ring-1 ring-inset ring-#{ResultsComponent.response_color(@answer)}-500 hover:bg-#{ResultsComponent.response_color(@answer)}-800 #{if @user_vote_answer && @user_vote_answer != @answer, do: "opacity-40", else: ""}"}
      >
        <%= if assigns[:label1] && assigns[:label2] do %>
          <span class="block">
            {if @user_vote_answer == @answer, do: "✓ "}
            {@label1}
          </span>
          <span class="block">
            {@label2}
          </span>
        <% else %>
          {if @user_vote_answer == @answer, do: "✓ "}
          <span>{String.capitalize(to_string(@answer))}</span>
        <% end %>
      </button>
    </div>
    """
  end

  attr :current_user_vote, :any, required: true
  attr :myself, :any, required: true
  attr :class, :string, default: ""

  def clear_vote_button(assigns) do
    ~H"""
    <div :if={@current_user_vote && @current_user_vote.answer} class={@class}>
      <%= if @current_user_vote.direct do %>
        <button
          phx-click="delete-direct-vote"
          phx-target={@myself}
          class="text-sm"
        >
          Clear direct vote
        </button>
      <% else %>
        via your Council
      <% end %>
    </div>
    """
  end

  @impl true
  def handle_event("vote", %{"response" => response}, %{assigns: %{current_user: nil}} = socket) do
    _ = response
    {:noreply, socket}
  end

  def handle_event("vote", %{"response" => response}, socket) do
    %{
      assigns: %{
        current_user: current_user,
        statement: statement
      }
    } = socket

    case Votes.create_or_update(%{
           statement_id: statement.id,
           answer: response,
           author_id: current_user.author_id,
           user_id: current_user.id,
           direct: true
         }) do
      {:ok, vote} ->
        vote = Votes.get_vote(vote.id, preload: [:opinion])
        send(self(), {:voted, vote})
        Track.event("Vote", current_user)

        socket =
          socket
          |> assign(:current_user_vote, vote)
          |> assign(:voted_this_session, true)
          |> push_event("vote-saved", %{})
          |> maybe_assign_results_variables()

        {:noreply, socket}

      {:error, :voting_consent_required} ->
        {:noreply, put_flash(socket, :error, "Enable voting before recording a vote.")}

      {:error, error} ->
        Logger.error("Error creating vote: #{inspect(error)}")
        {:noreply, put_flash(socket, :error, "Error creating vote.")}
    end
  end

  def handle_event("delete-direct-vote", _, %{assigns: %{current_user: nil}} = socket) do
    socket =
      socket
      |> assign(:display_results, false)
      |> assign(:current_user_vote, nil)

    {:noreply, assign(socket, current_user_vote: nil)}
  end

  def handle_event(
        "delete-direct-vote",
        _,
        %{assigns: %{current_user_vote: %{opinion_id: nil}}} = socket
      ) do
    %{
      assigns: %{
        current_user_vote: current_user_vote,
        current_user: current_user,
        statement: statement
      }
    } = socket

    result = Votes.delete_vote(current_user_vote)

    case result do
      {:ok, _} ->
        Track.event("Delete Vote", current_user)

        # Load it in case she's delegating now
        vote =
          Votes.get_by(
            [author_id: current_user.author_id, statement_id: statement.id],
            preload: [:opinion]
          )

        send(self(), {:voted, vote})

        socket =
          socket
          |> assign(:current_user_vote, vote)
          |> maybe_assign_results_variables()

        {:noreply, socket}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Error deleting vote.")}
    end
  end

  def handle_event("delete-direct-vote", _, socket) do
    extra =
      if socket.assigns.current_user_vote.answer == :abstain do
        ""
      else
        " Or just vote Abstain and keep the comment."
      end

    send(
      self(),
      {:put_flash, :error,
       "To delete your direct vote, you must first delete your comment.#{extra}"}
    )

    {:noreply, socket}
  end

  def handle_event("toggle-country-results", _params, socket) do
    %{assigns: %{statement: statement}} = socket

    socket =
      if socket.assigns.show_country_results do
        assign(socket, :show_country_results, false)
      else
        socket
        |> assign(:show_country_results, true)
        |> assign(
          :country_vote_frequencies,
          VoteFrequencies.get_by_country(statement.id, socket.assigns.country_results_filters)
        )
      end

    {:noreply, socket}
  end

  def handle_event("toggle-country-results-filter", %{"filter" => filter}, socket) do
    %{assigns: %{statement: statement}} = socket

    filters =
      VoteFrequencies.toggle_country_filter(socket.assigns.country_results_filters, filter)

    socket =
      socket
      |> assign(:show_country_results, true)
      |> assign(:country_results_filters, filters)
      |> assign(:country_vote_frequencies, VoteFrequencies.get_by_country(statement.id, filters))

    {:noreply, socket}
  end

  defp maybe_assign_results_variables(%{assigns: %{page: page}} = socket)
       when page in [:statements_index, :author_show, :home_index] do
    assign_results_variables(socket)
  end

  defp maybe_assign_results_variables(socket), do: socket

  defp assign_country_result_defaults(socket) do
    socket
    |> assign_new(:show_country_results, fn -> false end)
    |> assign_new(:country_vote_frequencies, fn -> nil end)
    |> assign_new(:country_results_filters, fn -> VoteFrequencies.default_country_filters() end)
  end

  defp assign_results_variables(socket) do
    %{assigns: %{statement: statement}} = socket

    socket
    |> assign(:display_results, true)
    |> assign(:vote_frequencies, VoteFrequencies.get(statement.id))
    |> assign(:total_votes, Votes.count_by_statement(statement.id))
    |> maybe_reload_country_vote_frequencies()
  end

  defp maybe_reload_country_vote_frequencies(%{assigns: %{show_country_results: true}} = socket) do
    assign(
      socket,
      :country_vote_frequencies,
      VoteFrequencies.get_by_country(
        socket.assigns.statement.id,
        socket.assigns.country_results_filters
      )
    )
  end

  defp maybe_reload_country_vote_frequencies(socket), do: socket
end
