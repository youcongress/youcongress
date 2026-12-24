defmodule YouCongressWeb.ReconsiderLive.Show do
  use YouCongressWeb, :live_view

  alias YouCongress.Accounts
  alias YouCongress.Accounts.User
  alias YouCongress.Reconsiderations
  alias YouCongress.Reconsiderations.Counts
  alias YouCongress.Privacy.VotingConsent
  alias YouCongress.YouTube
  alias YouCongressWeb.Components.LoginButtons
  alias YouCongressWeb.ReconsiderLive.OpinionCount

  @answers [:for, :abstain, :against]
  @empty_response_params %{"answers" => %{}}
  @impl true
  def mount(%{"username" => username, "slug" => slug}, session, socket) do
    current_user = assign_current_user(socket, session["user_token"]).assigns.current_user

    reconsideration =
      Reconsiderations.get_reconsideration_by_username_and_slug!(username, slug)

    return_to =
      ~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}"

    draft_consent_path = ~p"/account/voting?#{%{return_to: return_to <> "?save_draft=true"}}"

    socket =
      socket
      |> assign(:current_user, current_user)
      |> assign(:reconsideration, reconsideration)
      |> assign(:can_manage_reconsideration, manager?(current_user, reconsideration))
      |> assign(:return_to, return_to)
      |> assign(:draft_consent_path, draft_consent_path)
      |> assign(:answers, @answers)
      |> assign(:form_params, @empty_response_params)
      |> assign(:removal_ref, nil)
      |> assign(:load_video, false)
      |> assign(:page_title, reconsideration.title)
      |> assign(
        :canonical_url,
        url(~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}")
      )
      |> assign(
        :page_description,
        reconsideration.description || default_description(reconsideration)
      )
      |> assign(:page_image, url(~p"/images/social-reconsider-v2.png"))
      |> assign(
        :page_image_alt,
        "Reconsider by YouCongress: measure how articles and videos change minds"
      )
      |> assign(:page_image_width, 1200)
      |> assign(:page_image_height, 630)
      |> assign_participation()
      |> assign(:counted, MapSet.new())
      |> assign(
        :counts,
        if(manager?(current_user, reconsideration), do: Counts.totals(reconsideration.id))
      )

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    if socket.assigns.can_manage_reconsideration and params["results"] == "true" do
      {:noreply,
       socket
       |> assign(:show_results, true)
       |> assign(:stats, Reconsiderations.stats(socket.assigns.reconsideration))}
    else
      {:noreply,
       socket
       |> assign(:show_results, socket.assigns.completed)
       |> assign(:stats, if(socket.assigns.completed, do: socket.assigns.stats, else: nil))}
    end
  end

  # Client stages carry only a fixed name. Deduplicate within this LiveView
  # and reserve the saved counter for a successful database submission.
  defp count_stage(socket, stage) do
    if socket.assigns.can_manage_reconsideration or MapSet.member?(socket.assigns.counted, stage) do
      socket
    else
      Counts.increment(socket.assigns.reconsideration.id, stage)
      update(socket, :counted, &MapSet.put(&1, stage))
    end
  end

  @impl true
  def handle_event("progress", %{"stage" => stage}, socket)
      when stage in ~w(visit started completed sign_in signed_in) do
    user = socket.assigns.current_user

    if (stage == "signed_in" and is_nil(user)) or (stage == "sign_in" and not is_nil(user)),
      do: {:noreply, socket},
      else: {:noreply, count_stage(socket, stage)}
  end

  def handle_event("progress", _, socket), do: {:noreply, socket}

  def handle_event("load-video", _params, socket) do
    {:noreply, assign(socket, :load_video, true)}
  end

  def handle_event("unload-video", _params, socket) do
    {:noreply, assign(socket, :load_video, false)}
  end

  def handle_event("submit", _params, %{assigns: %{removal_ref: ref}} = socket)
      when is_reference(ref) do
    {:noreply, socket}
  end

  def handle_event("submit", %{"response" => params}, socket) do
    params = Map.take(params, ["answers"])

    if complete?(params, socket.assigns.reconsideration) do
      submit_response(socket, params)
    else
      {:noreply,
       socket
       |> assign(:form_params, params)
       |> put_flash(:error, "Choose a before and now answer for every statement.")}
    end
  end

  def handle_event("submit", _params, socket) do
    {:noreply, put_flash(socket, :error, "Choose a before and now answer for every statement.")}
  end

  def handle_event(
        "select-answer",
        %{"statement-id" => statement_id, "moment" => moment, "answer" => answer},
        socket
      )
      when moment in ["before", "after"] and answer in ["for", "against", "abstain"] do
    answers =
      socket.assigns.form_params
      |> Map.get("answers", %{})
      |> Map.update(statement_id, %{moment => answer}, &Map.put(&1, moment, answer))

    {:noreply, update(socket, :form_params, &Map.put(&1, "answers", answers))}
  end

  def handle_event(
        "remove-response",
        _params,
        %{assigns: %{completed: true, current_user: %User{} = user}} = socket
      ) do
    %{reconsideration: reconsideration, personal_responses: responses} = socket.assigns

    [response | _] = Map.values(responses)
    response_id = response.id

    # Keep an accepted removal running if the participant leaves the page.
    task =
      Task.Supervisor.async_nolink(YouCongress.TaskSupervisor, fn ->
        Reconsiderations.remove_response(reconsideration, user, response_id)
      end)

    {:noreply,
     socket
     |> clear_flash()
     |> assign(
       removal_ref: task.ref,
       completed: false,
       show_results: false,
       form_params: @empty_response_params
     )}
  end

  def handle_event("remove-response", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({ref, result}, %{assigns: %{removal_ref: ref}} = socket)
      when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, finish_removal(socket, result)}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{assigns: %{removal_ref: ref}} = socket) do
    {:noreply, finish_removal(socket, {:error, reason})}
  end

  # The test adapter copies delivery receipts to the sending process.
  def handle_info({:email, %Swoosh.Email{}}, socket), do: {:noreply, socket}

  defp finish_removal(socket, result) do
    socket = socket |> assign(:removal_ref, nil) |> assign_participation()

    case result do
      {:ok, :removed} ->
        put_flash(socket, :info, "Your response has been removed.")

      {:error, :not_submitted} ->
        socket

      {:error, _reason} ->
        put_flash(socket, :error, "We could not remove your response. Please try again.")
    end
  end

  defp submit_response(socket, params) do
    case Reconsiderations.submit_response(
           socket.assigns.reconsideration,
           socket.assigns.current_user,
           params["answers"],
           []
         ) do
      {:ok, _responses} ->
        {:noreply,
         socket
         |> count_stage("saved")
         |> put_flash(:info, "Your response has been saved.")
         |> assign_participation()}

      {:error, :already_submitted} ->
        {:noreply, assign_participation(socket)}

      {:error, reason} when reason in [:invalid_answers, :incomplete_answers] ->
        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, "Choose a before and now answer for every statement.")}

      {:error, {:invalid_opinion, statement_id, changeset}} ->
        title =
          Enum.find(socket.assigns.reconsideration.reconsideration_statements, fn item ->
            item.statement_id == statement_id
          end).statement_title

        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, "The comment on “#{title}” #{changeset_error(changeset)}.")}

      {:error, :rate_limited} ->
        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, "Too many submissions. Please wait before trying again.")}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, "We could not save your response. Please try again.")}
    end
  end

  defp assign_participation(%{assigns: %{current_user: nil}} = socket) do
    socket
    |> assign(:completed, false)
    |> assign(:show_results, false)
    |> assign(:personal_responses, %{})
    |> assign(:stats, nil)
  end

  defp assign_participation(socket) do
    reconsideration = socket.assigns.reconsideration
    author_id = socket.assigns.current_user.author_id
    responses = Reconsiderations.responses_for_author(reconsideration.id, author_id)

    socket
    |> assign(:completed, responses != [])
    |> assign(:show_results, responses != [])
    |> assign(:personal_responses, Map.new(responses, &{&1.statement_id, &1}))
    |> assign(:stats, if(responses == [], do: nil, else: Reconsiderations.stats(reconsideration)))
  end

  defp changeset_error(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(&translate_error/1)
    |> Map.values()
    |> List.flatten()
    |> List.first()
    |> Kernel.||("Check the person's information and try again.")
  end

  defp complete?(params, reconsideration) do
    answers = params["answers"]

    Enum.all?(reconsideration.reconsideration_statements, fn item ->
      case answers[to_string(item.statement_id)] do
        %{"before" => before_answer, "after" => after_answer}
        when before_answer in ~w(for against abstain) and after_answer in ~w(for against abstain) ->
          true

        _ ->
          false
      end
    end)
  end

  defp selected_answer(form_params, statement_id, moment) do
    get_in(form_params, ["answers", to_string(statement_id), to_string(moment)])
  end

  defp drafted_comment(form_params, statement_id) do
    case selected_answer(form_params, statement_id, :comment) do
      comment when is_binary(comment) -> comment
      _ -> ""
    end
  end

  defp changed?(%{before_answer: before_answer, after_answer: after_answer}),
    do: before_answer != after_answer

  defp answer_label(:for), do: "For"
  defp answer_label(:against), do: "Against"
  defp answer_label(:abstain), do: "Abstain"

  defp answer_classes(:for),
    do: "peer-checked:border-green-600 peer-checked:bg-green-50 peer-checked:text-green-800"

  defp answer_classes(:against),
    do: "peer-checked:border-red-600 peer-checked:bg-red-50 peer-checked:text-red-800"

  defp answer_classes(:abstain),
    do: "peer-checked:border-gray-600 peer-checked:bg-gray-100 peer-checked:text-gray-800"

  defp author_name(author), do: author.name || author.twitter_username || "YouCongress author"

  defp content_label(%{content_type: :video}), do: "video"
  defp content_label(_), do: "article"

  defp creator?(%{author_id: author_id}, %{creator_id: author_id}) when not is_nil(author_id),
    do: true

  defp creator?(_current_user, _reconsideration), do: false

  defp manager?(current_user, reconsideration) do
    creator?(current_user, reconsideration) or Accounts.admin?(current_user)
  end

  defp share_instruction(%{content_type: :video}) do
    "Add this link to your video's description or pin it in a comment."
  end

  defp share_instruction(_reconsideration) do
    "Add a link or button to this page in your article."
  end

  defp default_description(reconsideration) do
    "Did this #{content_label(reconsideration)} change your mind? Record your before and now positions."
  end

  defp results_toggle_path(reconsideration, true, false) do
    ~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}"
  end

  defp results_toggle_path(reconsideration, _show_results, _completed) do
    ~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}?results=true"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div
      id="reconsider-page"
      phx-hook="ReconsiderDraft"
      data-draft-key={"reconsider-draft:#{@reconsideration.id}"}
      data-completed={to_string(@completed)}
      data-draft-owner={if @current_user, do: to_string(@current_user.id), else: "guest"}
      class="mx-auto max-w-3xl px-4 py-8 sm:px-6"
    >
      <section
        :if={@can_manage_reconsideration}
        id="reconsider-share-banner"
        aria-label="Share your Reconsider page"
        class="mb-8 flex flex-col gap-3 rounded-xl border border-indigo-200 bg-indigo-50 px-4 py-3 sm:flex-row sm:items-center"
      >
        <div class="flex-1 text-sm text-indigo-950">
          <p class="font-semibold">Share this link with your audience</p>
          <p class="mt-0.5 text-indigo-800">{share_instruction(@reconsideration)}</p>
        </div>
        <button
          type="button"
          data-copy-current-url
          data-copy-url={@return_to}
          data-copy-success-label="Link copied!"
          aria-label="Copy link to your Reconsider page"
          class="inline-flex flex-none items-center justify-center gap-1.5 rounded-md bg-indigo-600 px-3 py-2 text-sm font-semibold text-white shadow-sm hover:bg-indigo-500 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
        >
          <.icon name="hero-link" class="h-4 w-4" /> Copy link
        </button>
        <.link
          :if={!@completed}
          id="reconsider-see-results"
          patch={results_toggle_path(@reconsideration, @show_results, @completed)}
          class="inline-flex flex-none items-center justify-center rounded-md border border-indigo-300 bg-white px-3 py-2 text-sm font-semibold text-indigo-700 shadow-sm hover:bg-indigo-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
        >
          {if @show_results and not @completed, do: "Hide results", else: "See results"}
        </.link>
      </section>

      <details :if={@counts} id="reconsider-counts" class="mb-6 rounded-xl border border-gray-200 p-4">
        <summary class="cursor-pointer font-semibold text-gray-800">Voting activity</summary>
        <dl class="mt-4 grid grid-cols-2 gap-3 sm:grid-cols-3">
          <div :for={
            {stage, label} <- [
              {"visit", "Visits"},
              {"started", "First answer"},
              {"completed", "All questions answered"},
              {"sign_in", "Sign-in started"},
              {"signed_in", "Returned signed in"},
              {"saved", "Votes saved"}
            ]
          }>
            <dt class="text-sm text-gray-600">{label}</dt>
            <dd class="text-xl font-semibold">{Map.get(@counts, stage, 0)}</dd>
          </div>
        </dl>
        <p class="mt-3 text-xs text-gray-500">
          Each step counts actions. Repeat visits can count again. Page managers are excluded. Signed-in voters skip sign-in. Refresh for new totals.
        </p>
      </details>

      <div class="mb-8 text-center">
        <p class="mb-2 text-sm font-semibold uppercase tracking-wide text-indigo-600">Reconsider</p>
        <h1 class="text-3xl font-bold tracking-tight text-gray-900">{@reconsideration.title}</h1>
        <p class="mt-3 text-gray-600">
          {@reconsideration.description || default_description(@reconsideration)}
        </p>
        <p
          :if={!@reconsideration.hide_creator_attribution}
          id="reconsider-creator-attribution"
          class="mt-2 text-sm text-gray-500"
        >
          Created on YouCongress by {author_name(@reconsideration.creator)}
        </p>
        <%= if video_id = YouTube.video_id(@reconsideration) do %>
          <div class="mx-auto mt-6 aspect-video max-w-lg overflow-hidden rounded-xl bg-gray-100 shadow-sm">
            <iframe
              :if={@load_video}
              id="reconsider-youtube-video"
              class="h-full w-full"
              src={"https://www.youtube-nocookie.com/embed/#{video_id}?autoplay=1"}
              title={"YouTube video: #{@reconsideration.title}"}
              referrerpolicy="strict-origin-when-cross-origin"
              allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
              allowfullscreen
            ></iframe>
            <button
              :if={!@load_video}
              id="load-reconsider-video"
              type="button"
              phx-click="load-video"
              aria-describedby="reconsider-video-privacy"
              class="group relative flex h-full w-full items-center justify-center bg-gray-800 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
            >
              <img
                id="reconsider-video-preview"
                src={~p"/reconsider/#{@reconsideration.slug}/thumbnail"}
                alt=""
                width="480"
                height="360"
                class="absolute inset-0 h-full w-full object-cover"
              />
              <span class="absolute inset-0 bg-black/20 group-hover:bg-black/30" aria-hidden="true"></span>
              <span class="relative inline-flex items-center gap-2 rounded-lg bg-indigo-600 px-5 py-3 font-semibold text-white shadow-lg group-hover:bg-indigo-500">
                <.icon name="hero-play-solid" class="h-5 w-5" /> Play video
              </span>
            </button>
          </div>
          <div :if={!@load_video} class="mx-auto mt-2 max-w-lg">
            <p id="reconsider-video-privacy" class="text-xs leading-relaxed text-gray-600">
              Playing shares your IP address and browser data with YouTube.
              <.link
                href={~p"/privacy-policy#youtube-videos"}
                target="_blank"
                rel="noopener noreferrer"
                class="text-indigo-700 underline"
              >
                Privacy details
              </.link>
            </p>
          </div>
          <button
            :if={@load_video}
            id="unload-reconsider-video"
            type="button"
            phx-click="unload-video"
            class="mt-2 text-sm text-gray-500 underline"
          >
            Unload video
          </button>
        <% else %>
          <.link
            href={@reconsideration.content_url}
            target="_blank"
            rel="noopener noreferrer"
            class="mt-5 inline-flex items-center rounded-lg border border-indigo-200 bg-indigo-50 px-4 py-2 text-sm font-semibold text-indigo-700 hover:bg-indigo-100"
          >
            Open the original {content_label(@reconsideration)} ↗
          </.link>
        <% end %>
      </div>

      <%= if @show_results do %>
        <section id="reconsider-results" class="space-y-6">
          <p :if={@completed} role="status" class="text-center font-semibold text-green-700">
            Your votes have been counted.
          </p>
          <div class="rounded-xl border border-indigo-200 bg-indigo-50 p-6 text-center">
            <p class="text-sm font-semibold uppercase tracking-wide text-indigo-700">
              Community result
            </p>
            <p class="mt-2 text-4xl font-bold text-gray-900">{@stats.changed_percent}%</p>
            <p class="mt-1 text-gray-700">
              of {@stats.total_participants} authenticated {if @stats.total_participants == 1,
                do: "participant says",
                else: "participants say"} they changed at least one position.
            </p>
            <p class="mt-3 text-xs text-gray-500">
              This is a self-reported result from a self-selected audience, not a representative poll.
            </p>
          </div>

          <div
            :for={item <- @reconsideration.reconsideration_statements}
            id={"result-#{item.statement_id}"}
            class="rounded-xl border border-gray-200 bg-white p-5 shadow-sm"
          >
            <% response = @personal_responses[item.statement_id] %>
            <% statement_stat = Enum.find(@stats.statements, &(&1.statement_id == item.statement_id)) %>
            <h2 class="flex items-baseline justify-between gap-3 text-lg font-semibold text-gray-900">
              <.link
                href={~p"/p/#{item.statement.slug}"}
                class="hover:text-indigo-600 hover:underline"
              >
                {item.statement_title}
              </.link>
              <OpinionCount.render count={item.statement.opinions_count} />
            </h2>

            <div class="mt-4">
              <h3 class="text-sm font-semibold text-gray-700">Community responses</h3>
              <div
                id={"community-transitions-#{item.statement_id}"}
                class="mt-2 divide-y divide-gray-100 rounded-lg border border-gray-200"
              >
                <div
                  :for={transition <- statement_stat.transitions}
                  id={
                    "transition-#{item.statement_id}-#{transition.before_answer}-#{transition.after_answer}"
                  }
                  class="flex flex-wrap items-center gap-2 px-3 py-2 text-sm"
                >
                  <span>{answer_label(transition.before_answer)}</span>
                  <span class="text-gray-400" aria-hidden="true">→</span>
                  <span class="font-semibold text-gray-900">
                    {answer_label(transition.after_answer)}
                  </span>
                  <span class="ml-auto text-gray-600">
                    {transition.count} {if transition.count == 1, do: "response", else: "responses"} ({transition.percent}%)
                  </span>
                </div>
              </div>
            </div>

            <div class="mt-4">
              <div class="mb-1 flex justify-between text-xs text-gray-500">
                <span>{statement_stat.changed_percent}% reported changing</span>
                <span>{statement_stat.total} completed</span>
              </div>
              <div class="h-2 overflow-hidden rounded-full bg-gray-100">
                <div class={[
                  "h-full rounded-full bg-indigo-600",
                  percentage_width_class(statement_stat.changed_percent)
                ]}>
                </div>
              </div>
            </div>

            <div
              :if={response}
              id={"your-response-#{item.statement_id}"}
              class="mt-5 rounded-lg border border-gray-200 bg-gray-50 p-3"
            >
              <p class="text-xs font-semibold uppercase tracking-wide text-gray-500">Your response</p>
              <div class="mt-2 flex flex-wrap items-center gap-2 text-sm">
                <span class="rounded-full bg-white px-3 py-1 ring-1 ring-inset ring-gray-200">
                  Before: {answer_label(response.before_answer)}
                </span>
                <span aria-hidden="true">→</span>
                <span class="rounded-full bg-indigo-100 px-3 py-1 font-semibold text-indigo-800">
                  Now: {answer_label(response.after_answer)}
                </span>
                <span class={[
                  "ml-auto rounded-full px-3 py-1 font-semibold",
                  changed?(response) && "bg-amber-100 text-amber-800",
                  !changed?(response) && "bg-gray-200 text-gray-600"
                ]}>
                  {if changed?(response), do: "Changed", else: "Unchanged"}
                </span>
              </div>
            </div>
          </div>

          <.live_component
            :if={@completed && @reconsideration.group}
            module={YouCongressWeb.GroupLive.MembershipComponent}
            id="reconsider-group-membership"
            group={@reconsideration.group}
            current_user={@current_user}
          />
          <.live_component
            module={YouCongressWeb.ReconsiderLive.PublicOpinionsComponent}
            id="reconsider-opinions"
            reconsideration_id={@reconsideration.id}
            items={@reconsideration.reconsideration_statements}
          />
          <div :if={@completed} id="reconsider-response-actions" class="pt-2 text-center">
            <button
              id="remove-reconsider-response"
              type="button"
              phx-click="remove-response"
              data-confirm="Remove your response and any linked delegations? Any opinions you posted with this response will also be deleted."
              class="text-sm font-semibold text-red-700 hover:text-red-600 hover:underline"
            >
              Remove my response
            </button>
          </div>
        </section>
      <% else %>
        <.dynamic_tag
          tag_name={if VotingConsent.accepted?(@current_user), do: "form", else: "div"}
          id="reconsider-form"
          phx-submit={if VotingConsent.accepted?(@current_user), do: "submit"}
          class="space-y-6"
        >
          <div class="rounded-xl border border-gray-200 bg-white p-5 shadow-sm">
            <h2 class="text-xl font-semibold text-gray-900">Did this change your mind?</h2>
            <p class="mt-2 text-sm text-gray-600">
              For each statement, tell us what you thought before and what you think now.
            </p>
          </div>

          <fieldset
            :for={{item, index} <- Enum.with_index(@reconsideration.reconsideration_statements, 1)}
            id={"statement-#{item.statement_id}"}
            class="min-w-0 rounded-xl border border-gray-200 bg-white p-5 shadow-sm"
          >
            <legend class="w-full px-1 text-base font-semibold text-gray-900">
              <span class="flex items-baseline justify-between gap-3">
                <span>{index}. {item.statement_title}</span>
                <OpinionCount.render count={item.statement.opinions_count} />
              </span>
            </legend>

            <div class="mt-4 grid gap-5 md:grid-cols-2">
              <div>
                <p class="mb-2 text-sm font-semibold text-gray-700">
                  Before this {content_label(@reconsideration)}
                </p>
                <div class="grid grid-cols-3 gap-2">
                  <label :for={answer <- @answers} class="cursor-pointer">
                    <input
                      class="peer sr-only"
                      type="radio"
                      name={"response[answers][#{item.statement_id}][before]"}
                      value={answer}
                      phx-click={if VotingConsent.accepted?(@current_user), do: "select-answer"}
                      phx-value-statement-id={item.statement_id}
                      phx-value-moment="before"
                      phx-value-answer={answer}
                      checked={
                        selected_answer(@form_params, item.statement_id, :before) ==
                          to_string(answer)
                      }
                      required
                    />
                    <span class={[
                      "block rounded-lg border border-gray-200 px-2 py-2 text-center text-sm font-medium hover:bg-gray-50",
                      answer_classes(answer)
                    ]}>
                      {answer_label(answer)}
                    </span>
                  </label>
                </div>
              </div>

              <div>
                <p class="mb-2 text-sm font-semibold text-gray-700">Now</p>
                <div class="grid grid-cols-3 gap-2">
                  <label :for={answer <- @answers} class="cursor-pointer">
                    <input
                      class="peer sr-only"
                      type="radio"
                      name={"response[answers][#{item.statement_id}][after]"}
                      data-reconsider-after-vote
                      value={answer}
                      phx-click={if VotingConsent.accepted?(@current_user), do: "select-answer"}
                      phx-value-statement-id={item.statement_id}
                      phx-value-moment="after"
                      phx-value-answer={answer}
                      checked={
                        selected_answer(@form_params, item.statement_id, :after) ==
                          to_string(answer)
                      }
                      required
                    />
                    <span class={[
                      "block rounded-lg border border-gray-200 px-2 py-2 text-center text-sm font-medium hover:bg-gray-50",
                      answer_classes(answer)
                    ]}>
                      {answer_label(answer)}
                    </span>
                  </label>
                </div>
              </div>
            </div>
            <details
              id={"reconsider-comment-field-#{item.statement_id}"}
              data-reconsider-comment-field
              hidden={is_nil(selected_answer(@form_params, item.statement_id, :after))}
              phx-mounted={JS.ignore_attributes("open")}
              class="mt-4"
            >
              <summary class="w-fit cursor-pointer text-sm text-gray-500 hover:text-gray-700 hover:underline">
                Explain why
              </summary>
              <div class="mt-2 space-y-2">
                <label
                  for={"reconsider-comment-#{item.statement_id}"}
                  class="block text-sm font-semibold text-gray-700"
                >
                  Public comment (optional)
                </label>
                <textarea
                  id={"reconsider-comment-#{item.statement_id}"}
                  name={"response[answers][#{item.statement_id}][comment]"}
                  aria-describedby={"reconsider-comment-disclosure-#{item.statement_id}"}
                  data-reconsider-comment
                  rows="3"
                  class="block w-full rounded-md border-gray-300"
                >{drafted_comment(@form_params, item.statement_id)}</textarea>
                <p
                  id={"reconsider-comment-disclosure-#{item.statement_id}"}
                  class="text-sm text-gray-600"
                >
                  Saving with a comment publishes it and your after-vote under your name.
                  Leave it blank to keep your Reconsider vote private.
                </p>
              </div>
            </details>
          </fieldset>

          <section id="reconsider-save" tabindex="-1" class="space-y-4 scroll-mt-24">
            <div
              :if={!@current_user}
              id="reconsider-auth"
              class="rounded-xl border border-indigo-200 bg-indigo-50 p-5"
            >
              <h2 class="text-center text-2xl font-bold text-indigo-950">
                <span data-save-title>Save your votes</span>
                <span data-ready-title hidden>Your votes are ready!</span>
              </h2>
              <p class="mx-auto mt-2 max-w-md text-center text-gray-700">
                Sign in and enable voting to count your votes and compare them with the group.
              </p>
              <p class="mt-2 text-center text-sm text-gray-700">
                Votes are private unless you add a comment. A comment makes that vote public under your name.
              </p>
              <div class="mx-auto mt-5 max-w-sm" data-save-reconsider-draft>
                <LoginButtons.render
                  prominent
                  show_email={false}
                  return_to={@draft_consent_path}
                  email_action={:sign_up}
                />
              </div>
              <.live_component
                module={YouCongressWeb.ReconsiderLive.EmailLogin}
                id="reconsider-email"
                return_to={@draft_consent_path}
              />
              <p class="mt-3 text-xs text-gray-600">
                We save your answers, which may reveal political opinions.
                <.link
                  href={~p"/privacy-policy"}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="underline"
                >
                  Privacy policy
                </.link>
              </p>
            </div>

            <div :if={@current_user && !VotingConsent.accepted?(@current_user)} class="text-center">
              <.link
                id="reconsider-consent-link"
                href={@draft_consent_path}
                data-save-reconsider-draft
                class="block w-full rounded-lg bg-indigo-600 px-5 py-3 font-semibold text-white hover:bg-indigo-500"
              >
                Continue to save my response
              </.link>
              <p class="mt-3 text-xs text-gray-600">
                Your draft answers stay in this browser tab until you consent
                to saving them.
              </p>
            </div>

            <p :if={@removal_ref} role="status" class="text-center text-sm text-gray-600">
              Removing your response…
            </p>

            <button
              :if={VotingConsent.accepted?(@current_user)}
              type="submit"
              disabled={@removal_ref != nil}
              class="w-full rounded-lg bg-indigo-600 px-5 py-3 text-base font-semibold text-white shadow-sm hover:bg-indigo-500 disabled:opacity-50"
            >
              Save my response
            </button>

            <p class="text-center text-xs text-gray-500">
              Responses are shown in aggregate. If you have a public opinion on any of these
              statements, it may appear under your name in these results. You can remove your
              response at any time.
            </p>
          </section>

          <div
            id="reconsider-progress"
            hidden
            class="sticky bottom-0 z-10 rounded-t-xl border border-indigo-200 bg-white px-4 py-3 shadow-lg"
          >
            <div class="flex items-center justify-between gap-3">
              <p role="status" class="text-sm font-medium text-gray-800">
                <span data-count>0</span>
                of {length(@reconsideration.reconsideration_statements)} answered
                <span class="block text-xs text-gray-600">Not submitted yet</span>
              </p>
              <button
                type="button"
                hidden
                data-go-save
                class="rounded-lg bg-indigo-600 px-4 py-3 text-sm font-semibold text-white hover:bg-indigo-500"
              >
                Save my votes →
              </button>
            </div>
          </div>
        </.dynamic_tag>
      <% end %>
    </div>
    """
  end
end
