defmodule YouCongressWeb.VotingConsentController do
  use YouCongressWeb, :controller
  alias YouCongress.Privacy.VotingConsent
  alias YouCongressWeb.ReturnTo

  plug :hide_optional_account_prompts

  def show(conn, params) do
    ReturnTo.set_voting_locale(return_to(params))

    if VotingConsent.accepted?(conn.assigns.current_user) do
      redirect(conn, to: return_to(params))
    else
      render(conn, :show,
        return_to: return_to(params),
        error: nil,
        page_title: gettext("Enable voting")
      )
    end
  end

  def accept(conn, params) do
    ReturnTo.set_voting_locale(return_to(params))

    case VotingConsent.accept(
           conn.assigns.current_user,
           params["consent"] == "true",
           params["version"]
         ) do
      {:ok, _user} ->
        conn
        |> put_flash(
          :info,
          gettext(
            "Voting enabled for private votes, Reconsider responses and My Council delegations."
          )
        )
        |> redirect(to: return_to(params))

      {:error, reason} ->
        message =
          if reason == :account_incomplete,
            do: gettext("Confirm your email and that you are 18 or over before enabling voting."),
            else:
              gettext(
                "Please check the consent box to enable voting. You can also choose Not now."
              )

        conn
        |> put_status(:unprocessable_entity)
        |> render(:show,
          return_to: return_to(params),
          error: message,
          page_title: gettext("Enable voting")
        )
    end
  end

  def withdraw(conn, _params) do
    case VotingConsent.withdraw(conn.assigns.current_user) do
      {:ok, _user} ->
        conn
        |> put_flash(
          :info,
          "Consent withdrawn. Your private votes, Reconsider responses and Council delegations have been deleted."
        )
        |> redirect(to: ~p"/settings")

      {:error, _} ->
        conn
        |> put_flash(
          :error,
          "We could not withdraw consent. Please try again or contact support@youcongress.org."
        )
        |> redirect(to: ~p"/settings")
    end
  end

  defp hide_optional_account_prompts(conn, _opts),
    do: assign(conn, :hide_account_completion_banner, true)

  defp return_to(params), do: ReturnTo.after_voting(params["return_to"])
end
