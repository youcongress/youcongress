defmodule YouCongressWeb.EligibilityController do
  use YouCongressWeb, :controller

  alias YouCongress.{Accounts, Repo}
  alias YouCongress.Privacy.VotingConsent
  alias YouCongressWeb.ReturnTo

  plug :hide_optional_account_prompts

  def show(conn, _params) do
    render_form(conn, nil)
  end

  def confirm(conn, %{"adult" => "true"} = params) do
    case confirm_choices(conn.assigns.current_user, params) do
      {:ok, user} ->
        result = YouCongress.PendingActions.process_staged(user)
        path = destination(get_session(conn, :age_return_to))
        path = if VotingConsent.accepted?(user), do: path, else: ReturnTo.without_voting(path)

        conn
        |> delete_session(:age_return_to)
        |> maybe_pending_error(result)
        |> redirect(to: path)

      {:error, _reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render_form("Please review the current voting consent and choose again.")
    end
  end

  def confirm(conn, _params) do
    conn
    |> put_status(:unprocessable_entity)
    |> render_form("Please confirm you are 18 or over to participate.")
  end

  defp confirm_choices(user, %{"consent" => "true"} = params) do
    Repo.transact(fn ->
      with {:ok, adult} <- Accounts.confirm_adult_eligibility(user, true) do
        VotingConsent.accept(adult, true, params["version"])
      end
    end)
  end

  defp confirm_choices(user, _params), do: Accounts.confirm_adult_eligibility(user, true)

  defp destination(path) do
    case URI.parse(ReturnTo.sanitize(path) || "/") do
      %URI{path: "/account/voting", query: query} ->
        ReturnTo.after_voting(URI.decode_query(query || "")["return_to"])

      uri ->
        URI.to_string(uri)
    end
  end

  defp render_form(conn, error) do
    user = conn.assigns.current_user

    ReturnTo.set_voting_locale(destination(get_session(conn, :age_return_to)))

    render(conn, :show,
      offer_voting: Accounts.sign_up_complete?(user) && !VotingConsent.accepted?(user),
      error: error && Gettext.gettext(YouCongressWeb.Gettext, error),
      page_title: gettext("Before you participate")
    )
  end

  defp maybe_pending_error(conn, :ok), do: conn

  defp maybe_pending_error(conn, _),
    do: put_flash(conn, :error, "Your earlier action could not be saved. Please try it again.")

  defp hide_optional_account_prompts(conn, _opts),
    do: assign(conn, :hide_account_completion_banner, true)
end
