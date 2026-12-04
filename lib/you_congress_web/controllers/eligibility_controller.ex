defmodule YouCongressWeb.EligibilityController do
  use YouCongressWeb, :controller

  alias YouCongress.Accounts
  alias YouCongressWeb.ReturnTo

  plug :hide_optional_account_prompts

  def show(conn, _params) do
    render(conn, :show, error: nil, page_title: "Before you participate")
  end

  def confirm(conn, %{"adult" => "true"}) do
    {:ok, user} = Accounts.confirm_adult_eligibility(conn.assigns.current_user, true)
    result = YouCongress.PendingActions.process_staged(user)
    return_to = ReturnTo.sanitize(get_session(conn, :age_return_to)) || ~p"/"

    conn
    |> delete_session(:age_return_to)
    |> maybe_pending_error(result)
    |> redirect(to: return_to)
  end

  def confirm(conn, _params) do
    conn
    |> put_status(:unprocessable_entity)
    |> render(:show,
      error: "Please confirm you are 18 or over to participate.",
      page_title: "Before you participate"
    )
  end

  defp maybe_pending_error(conn, :ok), do: conn

  defp maybe_pending_error(conn, _),
    do: put_flash(conn, :error, "Your earlier action could not be saved. Please try it again.")

  defp hide_optional_account_prompts(conn, _opts),
    do: assign(conn, :hide_account_completion_banner, true)
end
