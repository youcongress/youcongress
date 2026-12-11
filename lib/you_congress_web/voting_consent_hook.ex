defmodule YouCongressWeb.VotingConsentHook do
  @moduledoc false
  import Phoenix.Component
  import Phoenix.LiveView
  alias YouCongress.Privacy.VotingConsent
  alias YouCongressWeb.ReturnTo

  @reconsider_events ~w(submit select-answer toggle-delegate select-council-list new-person-change
    add-delegate remove-extra-delegate restore-draft-delegates toggle-new-person add-new-person remove-new-person)

  def on_mount(:default, _params, _session, socket) do
    socket =
      socket
      |> assign(:show_voting_consent, false)
      |> assign(:voting_return_to, "/")
      |> attach_hook(:voting_consent, :handle_event, &handle_event/3)

    socket =
      if socket.root_pid == self() or socket.parent_pid == nil do
        attach_hook(socket, :voting_return_to, :handle_params, fn _params, url, socket ->
          socket = assign(socket, :voting_return_to, ReturnTo.from_url(url) || "/")

          if socket.view == YouCongressWeb.TrustLive.Council && socket.assigns.current_user &&
               !VotingConsent.accepted?(socket.assigns.current_user) do
            path =
              "/account/voting?" <>
                URI.encode_query(%{return_to: socket.assigns.voting_return_to})

            {:halt, redirect(socket, to: path)}
          else
            {:cont, socket}
          end
        end)
      else
        socket
      end

    {:cont, socket}
  end

  defp handle_event("open-voting-consent", _params, socket),
    do: {:halt, assign(socket, :show_voting_consent, true)}

  defp handle_event("close-voting-consent", _params, socket),
    do: {:halt, assign(socket, :show_voting_consent, false)}

  defp handle_event("vote", _params, %{view: YouCongressWeb.HomeLive.Index} = socket) do
    if VotingConsent.accepted?(socket.assigns.current_user),
      do: {:cont, socket},
      else: {:halt, assign(socket, :show_voting_consent, true)}
  end

  defp handle_event(event, _params, %{view: YouCongressWeb.ReconsiderLive.Show} = socket)
       when event in @reconsider_events do
    require_voting_consent(socket)
  end

  defp handle_event(
         "delegate-keydown",
         %{"key" => "Enter"},
         %{view: YouCongressWeb.ReconsiderLive.Show, assigns: %{delegate_results: [_ | _]}} =
           socket
       ) do
    require_voting_consent(socket)
  end

  defp handle_event(_event, _params, %{view: YouCongressWeb.TrustLive.Council} = socket) do
    user = socket.assigns.current_user
    user = user && YouCongress.Accounts.get_user!(user.id)

    if is_nil(user) || VotingConsent.accepted?(user),
      do: {:cont, socket},
      else: {:halt, assign(socket, :show_voting_consent, true)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp require_voting_consent(socket) do
    if VotingConsent.accepted?(socket.assigns.current_user),
      do: {:cont, socket},
      else: {:halt, assign(socket, :show_voting_consent, true)}
  end
end
