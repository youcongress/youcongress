defmodule YouCongressWeb.ReconsiderLive.Show do
  use YouCongressWeb, :live_view

  alias YouCongress.Accounts
  alias YouCongress.Accounts.User
  alias YouCongress.Reconsiderations
  alias YouCongress.Reconsiderations.Counts
  alias YouCongress.Reconsiderations.Updates
  alias YouCongress.Privacy.VotingConsent
  alias YouCongress.YouTube
  alias YouCongressWeb.Components.LoginButtons
  alias YouCongressWeb.ReconsiderLive.OpinionCount

  @answers [:for, :abstain, :against]
  @empty_response_params %{"answers" => %{}}
  @impl true
  def mount(%{"username" => username, "slug" => slug}, session, socket) do
    Gettext.put_locale(YouCongressWeb.Gettext, "en")

    current_user = assign_current_user(socket, session["user_token"]).assigns.current_user

    reconsideration =
      Reconsiderations.get_reconsideration_by_username_and_slug!(username, slug)

    manager = manager?(current_user, reconsideration)
    if connected?(socket), do: Updates.subscribe(reconsideration.id, manager)

    return_to =
      ~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}"

    save_path = return_to <> "?save_draft=true"
    draft_consent_path = ~p"/account/voting?#{%{return_to: save_path}}"

    socket =
      socket
      |> assign(:current_user, current_user)
      |> assign(:guest_counted, false)
      |> assign(:segment, "all")
      |> assign(:reconsideration, reconsideration)
      |> assign(:can_manage_reconsideration, manager)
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
        if(manager, do: Counts.totals(reconsideration.id))
      )

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    if socket.assigns.can_manage_reconsideration and params["results"] == "true" do
      {:noreply,
       socket
       |> assign(:show_results, true)
       |> refresh_results()}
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
      Updates.activity_changed(socket.assigns.reconsideration.id)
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

  def handle_event("delete-all-results", %{"version" => version}, socket) do
    %{current_user: user, reconsideration: page} = socket.assigns

    if Accounts.admin?(user) and version == to_string(page.results_version) do
      case Reconsiderations.delete_all_results(user, page) do
        {:ok, _} ->
          {:noreply, put_flash(socket, :info, gettext("All results have been deleted."))}

        {:error, _} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext("Could not delete results. Refresh the page and try again.")
           )}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("delete-all-results", _, socket), do: {:noreply, socket}

  def handle_event("filter-results", %{"segment" => segment}, socket) do
    if socket.assigns.stats && Map.has_key?(socket.assigns.stats, segment),
      do: {:noreply, assign(socket, :segment, segment)},
      else: {:noreply, socket}
  end

  # Guest answers and receipts travel separately, without the account session.
  def handle_event(
        "guest-counted",
        %{"counted" => counted, "version" => version},
        %{assigns: %{current_user: nil, reconsideration: %{results_version: version}}} = socket
      )
      when is_boolean(counted) do
    {:noreply, socket |> assign(guest_counted: counted, segment: "all") |> refresh_results()}
  end

  def handle_event(
        "claim-guest",
        %{"receipt" => receipt},
        %{assigns: %{current_user: %User{} = user, removal_ref: nil}} = socket
      )
      when is_binary(receipt) do
    result = Reconsiderations.claim_anonymous(socket.assigns.reconsideration, user, receipt, nil)
    finish_submission(socket, %{"receipt" => receipt}, result)
  end

  def handle_event(event, _, socket) when event in ~w(guest-counted claim-guest filter-results),
    do: {:noreply, socket}

  def handle_event("submit", _, %{assigns: %{completed: true}} = socket), do: {:noreply, socket}

  def handle_event("submit", _params, %{assigns: %{removal_ref: ref}} = socket)
      when is_reference(ref) do
    {:noreply, socket}
  end

  def handle_event("submit", %{"response" => params}, socket) do
    params = Map.take(params, ["answers", "receipt"])

    if complete?(params, socket.assigns.reconsideration) do
      submit_response(socket, params)
    else
      {:noreply,
       socket
       |> assign(:form_params, params)
       |> put_flash(:error, gettext("Choose a before and now answer for every statement."))}
    end
  end

  def handle_event("submit", _params, socket) do
    {:noreply,
     put_flash(socket, :error, gettext("Choose a before and now answer for every statement."))}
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
  def handle_info({:results_deleted, version}, socket) do
    %{reconsideration: page, can_manage_reconsideration: manager, show_results: showing} =
      socket.assigns

    if version > page.results_version do
      {:noreply,
       socket
       |> assign(
         reconsideration: %{page | results_version: version},
         guest_counted: false,
         completed: false,
         personal_responses: %{},
         show_results: manager and showing,
         segment: "all",
         form_params: @empty_response_params
       )
       |> refresh_results()}
    else
      {:noreply, socket}
    end
  end

  def handle_info(:results_changed, socket) do
    {:noreply, socket |> refresh_results() |> refresh_activity()}
  end

  def handle_info(:activity_changed, socket), do: {:noreply, refresh_activity(socket)}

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
        put_flash(socket, :info, gettext("Your response has been removed."))

      {:error, :not_submitted} ->
        socket

      {:error, _reason} ->
        put_flash(socket, :error, gettext("We could not remove your response. Please try again."))
    end
  end

  defp submit_response(socket, params) do
    %{reconsideration: page, current_user: user} = socket.assigns

    result =
      case params["receipt"] do
        receipt when receipt in [nil, ""] ->
          Reconsiderations.submit_response(page, user, params["answers"], [])

        receipt ->
          Reconsiderations.claim_anonymous(page, user, receipt, params["answers"])
      end

    finish_submission(socket, params, result)
  end

  defp finish_submission(socket, params, result) do
    case result do
      {:ok, _responses} ->
        {:noreply,
         socket
         |> count_submission(params)
         |> push_event("reconsider-submitted", %{})
         |> put_flash(:info, gettext("Your response has been saved."))
         |> assign_participation()}

      {:error, reason} when reason in [:invalid_receipt, :spent] ->
        {:noreply,
         socket
         |> push_event("guest-unavailable", %{})
         |> assign_participation()
         |> put_flash(
           :error,
           gettext("This receipt has expired or was already used. No new vote was recorded.")
         )}

      {:error, reason} when reason in [:already_submitted, :not_submitted] ->
        {:noreply, assign_participation(socket)}

      {:error, reason} when reason in [:invalid_answers, :incomplete_answers] ->
        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, gettext("Choose a before and now answer for every statement."))}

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
         |> put_flash(:error, gettext("Too many submissions. Please wait before trying again."))}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:form_params, params)
         |> put_flash(:error, gettext("We could not save your response. Please try again."))}
    end
  end

  defp count_submission(socket, %{"receipt" => token}) when is_binary(token) and token != "",
    do: push_event(socket, "guest-transferred", %{})

  defp count_submission(socket, _), do: count_stage(socket, "saved")

  defp assign_participation(socket) do
    %{reconsideration: page, current_user: user} = socket.assigns

    responses =
      if user, do: Reconsiderations.responses_for_author(page.id, user.author_id), else: []

    socket
    |> assign(:completed, responses != [])
    |> assign(:show_results, responses != [])
    |> assign(:segment, "all")
    |> assign(:personal_responses, Map.new(responses, &{&1.statement_id, &1}))
    |> refresh_results()
  end

  defp refresh_activity(%{assigns: %{can_manage_reconsideration: true}} = socket) do
    assign(socket, :counts, Counts.totals(socket.assigns.reconsideration.id))
  end

  defp refresh_activity(socket), do: socket

  defp refresh_results(socket) do
    page = socket.assigns.reconsideration

    if socket.assigns.show_results or socket.assigns.guest_counted do
      stats = page |> Reconsiderations.result_stats() |> hide_empty_unverified()

      segment =
        if Map.has_key?(stats, socket.assigns.segment), do: socket.assigns.segment, else: "all"

      assign(socket, stats: stats, segment: segment)
    else
      assign(socket, stats: nil)
    end
  end

  defp hide_empty_unverified(%{"unverified" => %{total_participants: 0}} = stats),
    do: Map.delete(stats, "unverified")

  defp hide_empty_unverified(stats), do: stats

  defp segment_label("all"), do: gettext("All")
  defp segment_label("anonymous"), do: gettext("Anonymous")
  defp segment_label("email"), do: gettext("Email verified")
  defp segment_label("phone"), do: gettext("Phone verified")
  defp segment_label("unverified"), do: gettext("Unverified")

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

  defp answer_label(:for), do: gettext("For")
  defp answer_label(:against), do: gettext("Against")
  defp answer_label(:abstain), do: gettext("Abstain")

  defp answer_classes(:for),
    do: "peer-checked:border-green-600 peer-checked:bg-green-50 peer-checked:text-green-800"

  defp answer_classes(:against),
    do: "peer-checked:border-red-600 peer-checked:bg-red-50 peer-checked:text-red-800"

  defp answer_classes(:abstain),
    do: "peer-checked:border-gray-600 peer-checked:bg-gray-100 peer-checked:text-gray-800"

  defp author_name(author), do: author.name || author.twitter_username || "YouCongress author"

  defp content_label(%{content_type: :video}), do: gettext("video")
  defp content_label(_), do: gettext("article")

  defp creator?(%{author_id: author_id}, %{creator_id: author_id}) when not is_nil(author_id),
    do: true

  defp creator?(_current_user, _reconsideration), do: false

  defp manager?(current_user, reconsideration) do
    creator?(current_user, reconsideration) or Accounts.admin?(current_user)
  end

  defp share_instruction(%{content_type: :video}) do
    gettext("Add this link to your video's description or pin it in a comment.")
  end

  defp share_instruction(_reconsideration) do
    gettext("Add a link or button to this page in your article.")
  end

  defp default_description(reconsideration) do
    gettext("Did this %{content} change your mind? Record your before and now positions.",
      content: content_label(reconsideration)
    )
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
      lang="en"
      phx-hook="ReconsiderDraft"
      data-draft-key={"reconsider-draft:#{@reconsideration.id}"}
      data-completed={to_string(@completed)}
      data-guest-counted={to_string(@guest_counted)}
      data-page-id={@reconsideration.id}
      data-results-version={@reconsideration.results_version}
      data-guest-url={~p"/reconsider/anonymous"}
      data-can-transfer={to_string(VotingConsent.accepted?(@current_user))}
      data-receipt-error={
        gettext("This receipt has expired or was already used. No new vote was recorded.")
      }
      data-save-error={gettext("Could not confirm your anonymous vote. Retry before signing in.")}
      data-storage-error={
        gettext("Enable browser storage to count your answers anonymously, or sign in.")
      }
      data-limit-error={gettext("Too many submissions. Please wait before trying again.")}
      data-remove-confirm={gettext("Remove this anonymous response?")}
      data-draft-owner={if @current_user, do: to_string(@current_user.id), else: "guest"}
      class="mx-auto max-w-3xl px-4 py-8 sm:px-6"
    >
      <section
        :if={@can_manage_reconsideration}
        id="reconsider-share-banner"
        aria-label={gettext("Share your Reconsider page")}
        class="mb-8 flex flex-col gap-3 rounded-xl border border-indigo-200 bg-indigo-50 px-4 py-3 sm:flex-row sm:items-center"
      >
        <div class="flex-1 text-sm text-indigo-950">
          <p class="font-semibold">{gettext("Share this link with your audience")}</p>
          <p class="mt-0.5 text-indigo-800">{share_instruction(@reconsideration)}</p>
        </div>
        <button
          type="button"
          data-copy-current-url
          data-copy-url={@return_to}
          data-copy-success-label={gettext("Link copied!")}
          aria-label={gettext("Copy link to your Reconsider page")}
          class="inline-flex flex-none items-center justify-center gap-1.5 rounded-md bg-indigo-600 px-3 py-2 text-sm font-semibold text-white shadow-sm hover:bg-indigo-500 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
        >
          <.icon name="hero-link" class="h-4 w-4" /> {gettext("Copy link")}
        </button>
        <.link
          :if={!@completed}
          id="reconsider-see-results"
          patch={results_toggle_path(@reconsideration, @show_results, @completed)}
          class="inline-flex flex-none items-center justify-center rounded-md border border-indigo-300 bg-white px-3 py-2 text-sm font-semibold text-indigo-700 shadow-sm hover:bg-indigo-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
        >
          {if @show_results and not @completed,
            do: gettext("Hide results"),
            else: gettext("See results")}
        </.link>
      </section>

      <details :if={@counts} id="reconsider-counts" class="mb-6 rounded-xl border border-gray-200 p-4">
        <summary class="cursor-pointer font-semibold text-gray-800">
          {gettext("Voting activity")}
        </summary>
        <dl class="mt-4 grid grid-cols-2 gap-3 sm:grid-cols-3">
          <div :for={
            {stage, label} <- [
              {"visit", gettext("Visits")},
              {"started", gettext("First answer")},
              {"completed", gettext("All questions answered")},
              {"sign_in", gettext("Sign-in started")},
              {"signed_in", gettext("Returned signed in")},
              {"saved", gettext("Votes saved")}
            ]
          }>
            <dt class="text-sm text-gray-600">{label}</dt>
            <dd class="text-xl font-semibold">{Map.get(@counts, stage, 0)}</dd>
          </div>
        </dl>
        <p class="mt-3 text-xs text-gray-500">
          {gettext(
            "Each step counts actions. Repeat visits can count again. Page managers are excluded. Signed-in voters skip sign-in."
          )}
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
          {gettext("Created on YouCongress by")} {author_name(@reconsideration.creator)}
        </p>
        <p
          :if={@show_results || @guest_counted}
          id="reconsider-participants"
          aria-live="polite"
          aria-atomic="true"
          class="mt-2 flex items-center justify-center gap-1.5 text-sm text-gray-600"
        >
          <.icon name="hero-users" class="h-4 w-4" />
          {ngettext("%{count} participant", "%{count} participants", @stats["all"].total_participants)}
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
              data-engagement="source"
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
                <.icon name="hero-play-solid" class="h-5 w-5" /> {gettext("Play video")}
              </span>
            </button>
          </div>
          <div :if={!@load_video} class="mx-auto mt-2 max-w-lg">
            <p id="reconsider-video-privacy" class="text-xs leading-relaxed text-gray-600">
              {gettext("Playing shares your IP address and browser data with YouTube.")}
              <.link
                href={~p"/privacy-policy#youtube-videos"}
                target="_blank"
                rel="noopener noreferrer"
                class="text-indigo-700 underline"
              >
                {gettext("Privacy details")}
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
            {gettext("Unload video")}
          </button>
        <% else %>
          <.link
            href={@reconsideration.content_url}
            data-engagement="source"
            target="_blank"
            rel="noopener noreferrer"
            class="mt-5 inline-flex items-center rounded-lg border border-indigo-200 bg-indigo-50 px-4 py-2 text-sm font-semibold text-indigo-700 hover:bg-indigo-100"
          >
            {gettext("Open the original %{content} ↗", content: content_label(@reconsideration))}
          </.link>
        <% end %>
      </div>

      <div
        :if={@current_user}
        id="guest-transfer"
        phx-update="ignore"
        hidden
        class="my-4 space-y-3 rounded-xl bg-indigo-50 p-4 text-sm"
      >
        <p>
          {gettext(
            "This browser has an anonymous response. Moving it updates your private votes. If you already responded, your account answers stay unchanged and the anonymous copy is removed."
          )}
        </p>
        <button
          :if={VotingConsent.accepted?(@current_user)}
          type="button"
          data-claim-guest
          class="font-semibold text-indigo-700"
        >
          {gettext("Link this response to my account")}
        </button>
        <.link
          :if={!VotingConsent.accepted?(@current_user)}
          href={@draft_consent_path}
          data-save-reconsider-draft
          class="font-semibold text-indigo-700"
        >
          {gettext("Enable voting to link this response")}
        </.link>
      </div>
      <%= unless @show_results do %>
        <.dynamic_tag
          tag_name={if VotingConsent.accepted?(@current_user), do: "form", else: "div"}
          id="reconsider-form"
          phx-submit={if VotingConsent.accepted?(@current_user), do: "submit"}
          class="space-y-6"
        >
          <div class="rounded-xl border border-gray-200 bg-white p-5 shadow-sm">
            <h2 class="text-xl font-semibold text-gray-900">
              {gettext("Did this change your mind?")}
            </h2>
            <p class="mt-2 text-sm text-gray-600">
              {gettext("Results are live from the first vote. Small groups can reveal your answers.")}
            </p>
            <div :if={!@current_user} id="guest-privacy" class="mt-2 text-xs leading-5 text-gray-600">
              <p>
                {gettext("18+ · Auto-counted when complete · Visible in this browser for 30 days")}
              </p>
              <details>
                <summary class="cursor-pointer">
                  {gettext("Data controller")} · Hector Perez Arenas ·
                  <span class="text-indigo-700 underline">{gettext("Privacy and your rights")}</span>
                </summary>
                <p class="mt-2 text-sm">
                  {gettext(
                    "Results by verification status can reveal political opinions. Your browser receipt lets you edit or remove your answers. If you lose it or it expires, your vote stays counted."
                  )}
                  <.link
                    href={~p"/privacy-policy"}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="underline"
                  >{gettext("Privacy policy")}</.link>
                </p>
              </details>
            </div>
            <input
              :if={VotingConsent.accepted?(@current_user)}
              type="hidden"
              name="response[receipt]"
              value=""
            />
          </div>

          <fieldset
            :for={{item, index} <- Enum.with_index(@reconsideration.reconsideration_statements, 1)}
            id={"statement-#{item.statement_id}"}
            class="min-w-0 rounded-xl border border-gray-200 bg-white p-5 shadow-sm"
          >
            <legend class="w-full px-1 text-base font-semibold text-gray-900">
              {index}. {item.statement_title}
            </legend>

            <div class="mt-4 grid gap-5 md:grid-cols-2">
              <div>
                <p class="mb-2 text-sm font-semibold text-gray-700">
                  {gettext("Before this %{content}", content: content_label(@reconsideration))}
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
                      "block rounded-lg border border-gray-200 px-1 py-3 text-center text-sm font-medium hover:bg-gray-50 peer-focus-visible:ring-2 peer-focus-visible:ring-indigo-600",
                      answer_classes(answer)
                    ]}>
                      {answer_label(answer)}
                    </span>
                  </label>
                </div>
              </div>

              <div>
                <p class="mb-2 text-sm font-semibold text-gray-700">{gettext("Now")}</p>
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
                      "block rounded-lg border border-gray-200 px-1 py-3 text-center text-sm font-medium hover:bg-gray-50 peer-focus-visible:ring-2 peer-focus-visible:ring-indigo-600",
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
                {gettext("Explain why")}
              </summary>
              <div class="mt-2 space-y-2">
                <label
                  for={"reconsider-comment-#{item.statement_id}"}
                  class="block text-sm font-semibold text-gray-700"
                >
                  {gettext("Public comment (optional)")}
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
                  {gettext("Saving a comment publishes it and your current vote under your name.")}
                </p>
              </div>
            </details>
          </fieldset>

          <section id="reconsider-save" tabindex="-1" class="space-y-4 scroll-mt-24">
            <div
              :if={!@current_user}
              id="guest-feedback"
              phx-update="ignore"
              class="space-y-2 text-center"
            >
              <p hidden data-guest-pending role="status" class="text-sm">
                {gettext("Counting your answers…")}
              </p>
              <p hidden data-guest-error role="alert" class="text-sm text-red-700"></p>
              <button hidden type="button" data-guest-retry class="font-semibold text-indigo-700">{gettext(
                "Retry"
              )}</button>
              <button hidden type="button" data-guest-remove class="text-sm text-red-700 underline">{gettext(
                "Remove my response"
              )}</button>
            </div>
            <div
              :if={!@current_user}
              id="reconsider-auth"
              class="rounded-xl border border-indigo-200 bg-indigo-50 p-5"
            >
              <h2 class="text-center text-2xl font-bold text-indigo-950">
                {gettext("Save to your account (optional)")}
              </h2>
              <p
                :if={@guest_counted}
                class="mt-2 text-center font-semibold text-green-700"
                role="status"
              >
                {gettext("Your anonymous votes have been counted.")}
              </p>
              <p class="mt-2 text-center text-sm text-gray-700">
                {gettext(
                  "Sign in here to move these votes to your account after age confirmation and voting consent. Comments will be published with your name and vote."
                )}
              </p>
              <.link
                href={~p"/privacy-policy"}
                target="_blank"
                rel="noopener noreferrer"
                class="block text-center text-xs underline"
              >{gettext("Privacy policy")}</.link>
              <div>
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
              </div>
            </div>

            <div :if={@current_user && !VotingConsent.accepted?(@current_user)} class="text-center">
              <.link
                id="reconsider-consent-link"
                href={@draft_consent_path}
                data-save-reconsider-draft
                class="block w-full rounded-lg bg-indigo-600 px-5 py-3 font-semibold text-white hover:bg-indigo-500"
              >
                {gettext("Continue to save my response")}
              </.link>
              <p class="mt-3 text-xs text-gray-600">
                {gettext(
                  "Your draft answers stay in this browser tab until you consent to saving them."
                )}
              </p>
            </div>

            <p :if={@removal_ref} role="status" class="text-center text-sm text-gray-600">
              {gettext("Removing your response…")}
            </p>

            <button
              :if={VotingConsent.accepted?(@current_user)}
              type="submit"
              disabled={@removal_ref != nil}
              class="w-full rounded-lg bg-indigo-600 px-5 py-3 text-base font-semibold text-white shadow-sm hover:bg-indigo-500 disabled:opacity-50"
            >
              {gettext("Save my response")}
            </button>

            <p :if={@current_user} class="text-center text-xs text-gray-500">
              {gettext(
                "Public comments may appear under your name. You can remove your response anytime."
              )}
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
                {gettext("of %{total} answered",
                  total: length(@reconsideration.reconsideration_statements)
                )}
                <span class="block text-xs text-gray-600">{if @guest_counted,
                  do: gettext("Counted anonymously"),
                  else: gettext("Not submitted yet")}</span>
              </p>
              <button
                type="button"
                hidden
                data-go-save
                class="shrink-0 rounded-lg bg-indigo-600 px-3 py-3 text-sm font-semibold text-white hover:bg-indigo-500"
              >
                {if @current_user, do: gettext("Save my votes →"), else: gettext("See results ↓")}
              </button>
            </div>
          </div>
        </.dynamic_tag>
      <% end %>
      <%= if @show_results || @guest_counted do %>
        <section id="reconsider-results" tabindex="-1" class="space-y-6 mt-6">
          <p :if={@completed} role="status" class="text-center font-semibold text-green-700">
            {gettext("Your votes have been counted.")}
          </p>
          <% summary = @stats[@segment] %>
          <div class="rounded-xl border border-indigo-200 bg-indigo-50 p-4 text-center">
            <p class="text-sm font-semibold uppercase tracking-wide text-indigo-700">
              {gettext("Community result")}
            </p>
            <div
              id="reconsider-segments"
              role="group"
              aria-label={gettext("Filter participants")}
              class="mt-3 flex flex-wrap justify-center gap-1.5"
            >
              <button
                :for={segment <- Reconsiderations.segments()}
                :if={Map.has_key?(@stats, segment)}
                type="button"
                phx-click="filter-results"
                phx-value-segment={segment}
                aria-pressed={to_string(@segment == segment)}
                class="rounded-full border border-indigo-200 bg-white px-2.5 py-1.5 text-xs font-medium text-indigo-800 aria-pressed:bg-indigo-700 aria-pressed:text-white"
              >
                {segment_label(segment)} ({@stats[segment].total_participants})
              </button>
            </div>
            <div id="reconsider-summary" aria-live="polite" class="mt-3">
              <%= if summary.total_participants == 0 do %>
                <p class="text-sm text-gray-600">{gettext("No responses yet.")}</p>
              <% else %>
                <p class="text-4xl font-bold text-gray-900">{summary.changed_percent}%</p>
                <p class="mt-1 text-gray-700">
                  {gettext("%{changed} of %{total} changed at least one position.",
                    changed: summary.changed_participants,
                    total: summary.total_participants
                  )}
                </p>
              <% end %>
            </div>
          </div>

          <div
            :for={
              {item, row} <- Enum.zip(@reconsideration.reconsideration_statements, summary.statements)
            }
            :if={row.total > 0 || @personal_responses[item.statement_id]}
            id={"result-#{item.statement_id}"}
            class="rounded-xl border border-gray-200 bg-white p-5 shadow-sm"
          >
            <% response = @personal_responses[item.statement_id] %>
            <h2 class="flex items-baseline justify-between gap-3 text-lg font-semibold text-gray-900">
              <.link
                href={~p"/p/#{item.statement.slug}"}
                class="hover:text-indigo-600 hover:underline"
              >
                {item.statement_title}
              </.link>
              <OpinionCount.render count={item.statement.opinions_count} />
            </h2>

            <div :if={row.total > 0} class="mt-4">
              <h3 class="text-sm font-semibold text-gray-700">{gettext("Community responses")}</h3>
              <div
                id={"community-transitions-#{item.statement_id}"}
                class="mt-2 divide-y divide-gray-100 rounded-lg border border-gray-200"
              >
                <div
                  :for={transition <- row.transitions}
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
                    {ngettext("%{count} response", "%{count} responses", transition.count)} ({transition.percent}%)
                  </span>
                </div>
              </div>
              <div class="mt-4 mb-1 flex justify-between text-xs text-gray-500">
                <span>{row.changed_percent}% {gettext("reported changing")}</span>
                <span>{row.total} {gettext("completed")}</span>
              </div>
              <div class="h-2 overflow-hidden rounded-full bg-gray-100">
                <div class={[
                  "h-full rounded-full bg-indigo-600",
                  percentage_width_class(row.changed_percent)
                ]}>
                </div>
              </div>
            </div>

            <div
              :if={response}
              id={"your-response-#{item.statement_id}"}
              class="mt-5 rounded-lg border border-gray-200 bg-gray-50 p-3"
            >
              <p class="text-xs font-semibold uppercase tracking-wide text-gray-500">
                {gettext("Your response")}
              </p>
              <div class="mt-2 flex flex-wrap items-center gap-2 text-sm">
                <span class="rounded-full bg-white px-3 py-1 ring-1 ring-inset ring-gray-200">
                  {gettext("Before")}: {answer_label(response.before_answer)}
                </span>
                <span aria-hidden="true">→</span>
                <span class="rounded-full bg-indigo-100 px-3 py-1 font-semibold text-indigo-800">
                  {gettext("Now")}: {answer_label(response.after_answer)}
                </span>
                <span class={[
                  "ml-auto rounded-full px-3 py-1 font-semibold",
                  changed?(response) && "bg-amber-100 text-amber-800",
                  !changed?(response) && "bg-gray-200 text-gray-600"
                ]}>
                  {if changed?(response), do: gettext("Changed"), else: gettext("Unchanged")}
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
            :if={@segment == "all" && @current_user}
            module={YouCongressWeb.ReconsiderLive.PublicOpinionsComponent}
            id="reconsider-opinions"
            reconsideration_id={@reconsideration.id}
            items={@reconsideration.reconsideration_statements}
          />
          <div
            :if={Accounts.admin?(@current_user) && @stats["all"].total_participants > 0}
            class="border-t border-gray-200 pt-4 text-center"
          >
            <button
              id="reconsider-delete-all-results"
              type="button"
              phx-click="delete-all-results"
              phx-value-version={@reconsideration.results_version}
              data-confirm={
                gettext(
                  "Permanently delete all responses and results for this Reconsider page? Everyone can vote again. Site-wide votes, opinions, Council memberships and activity counts will remain. This cannot be undone."
                )
              }
              class="rounded-md border border-red-300 px-3 py-2 text-sm font-semibold text-red-700 hover:bg-red-50"
            >
              {gettext("Delete all results")}
            </button>
          </div>
          <div :if={@completed} id="reconsider-response-actions" class="pt-2 text-center">
            <button
              id="remove-reconsider-response"
              type="button"
              phx-click="remove-response"
              data-confirm={
                gettext(
                  "Remove your response and any linked delegations? Any opinions you posted with this response will also be deleted."
                )
              }
              class="text-sm font-semibold text-red-700 hover:text-red-600 hover:underline"
            >
              {gettext("Remove my response")}
            </button>
          </div>
        </section>
      <% end %>
    </div>
    """
  end
end
