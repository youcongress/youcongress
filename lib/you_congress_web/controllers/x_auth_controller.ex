defmodule YouCongressWeb.XAuthController do
  use YouCongressWeb, :controller

  require Logger

  alias YouCongress.Accounts
  alias YouCongress.Authors
  alias YouCongress.FeatureFlags
  alias YouCongress.X.XAPI
  alias YouCongress.Track
  alias YouCongressWeb.ReturnTo
  alias YouCongressWeb.UserAuth

  plug :ensure_x_login_enabled

  @doc """
  Initiates the X OAuth flow by redirecting to X's authorization URL.
  Stores the code_verifier and state in the session for verification in the callback.
  Optionally stores pending_actions (delegate_ids and votes) in session for processing after login.
  """
  def request(conn, params) do
    client_id = Application.get_env(:you_congress, :x_client_id)
    callback_url = Application.get_env(:you_congress, :x_callback_url)

    cond do
      params["link"] && is_nil(conn.assigns[:current_user]) ->
        conn
        |> put_flash(:error, "Please log in before linking an X account.")
        |> redirect(to: ReturnTo.log_in_path(nil, "/settings"))

      is_nil(client_id) or is_nil(callback_url) ->
        conn
        |> put_flash(:error, "X authentication is not configured.")
        |> redirect(to: ~p"/log_in")

      true ->
        {authorize_url, code_verifier, state} =
          XAPI.generate_authorize_url(client_id, callback_url)

        conn
        |> put_session(:x_oauth_code_verifier, code_verifier)
        |> put_session(:x_oauth_state, state)
        |> maybe_store_pending_actions(params["pending_actions"])
        |> maybe_store_return_to(request_return_to(conn, params))
        |> maybe_store_link_intent(params)
        |> redirect(external: authorize_url)
    end
  end

  # A link started from the settings page binds the provider identity to the
  # signed-in user in the callback instead of running the sign-in flow.
  defp maybe_store_link_intent(conn, params) do
    if params["link"] && conn.assigns[:current_user] do
      put_session(conn, :oauth_link, :x)
    else
      delete_session(conn, :oauth_link)
    end
  end

  defp maybe_store_pending_actions(conn, nil), do: conn

  defp maybe_store_pending_actions(conn, pending_actions) do
    put_session(
      conn,
      :oauth_pending_actions,
      YouCongress.PendingActions.without_voting_data(pending_actions)
    )
  end

  defp maybe_store_return_to(conn, return_to) do
    case ReturnTo.sanitize(return_to) do
      nil -> conn
      path -> put_session(conn, :oauth_return_to, path)
    end
  end

  defp request_return_to(conn, params) do
    [
      params["return_to"],
      referrer_return_to(conn),
      get_session(conn, :user_return_to),
      get_session(conn, :registration_return_to)
    ]
    |> Enum.find_value(&ReturnTo.sanitize/1)
  end

  defp referrer_return_to(conn) do
    conn
    |> get_req_header("referer")
    |> List.first()
    |> ReturnTo.from_same_origin_url(conn.host)
  end

  @doc """
  Handles the OAuth callback from X.
  Exchanges the authorization code for tokens, fetches user info,
  and either logs in an existing user or creates a new one.
  """
  def callback(conn, %{"code" => code, "state" => state}) do
    stored_state = get_session(conn, :x_oauth_state)
    code_verifier = get_session(conn, :x_oauth_code_verifier)
    link_intent = get_session(conn, :oauth_link)
    callback_url = Application.get_env(:you_congress, :x_callback_url)

    conn =
      conn
      |> delete_session(:x_oauth_code_verifier)
      |> delete_session(:x_oauth_state)
      |> delete_session(:oauth_link)

    cond do
      is_nil(stored_state) or state != stored_state ->
        Logger.warning("X OAuth state mismatch")

        conn
        |> put_flash(:error, "Authentication failed. Please try again.")
        |> redirect(to: ~p"/log_in")

      is_nil(code_verifier) ->
        Logger.warning("X OAuth code_verifier missing from session")

        conn
        |> put_flash(:error, "Authentication failed. Please try again.")
        |> redirect(to: ~p"/log_in")

      true ->
        handle_token_exchange(conn, code, code_verifier, callback_url, link_intent)
    end
  end

  def callback(conn, %{"error" => _error, "error_description" => _description}) do
    Logger.warning("X OAuth request was cancelled or denied")

    conn
    |> put_flash(:error, "Authentication was cancelled or denied.")
    |> redirect(to: ~p"/log_in")
  end

  def callback(conn, _params) do
    conn
    |> put_flash(:error, "Authentication failed. Please try again.")
    |> redirect(to: ~p"/log_in")
  end

  defp handle_token_exchange(conn, code, code_verifier, callback_url, link_intent) do
    case XAPI.fetch_token(code, code_verifier, callback_url) do
      {:ok, access_token, _refresh_token} ->
        handle_user_info(conn, access_token, link_intent)

      {:error, _reason} ->
        Logger.error("X token exchange failed")

        conn
        |> put_flash(:error, "Authentication failed. Please try again.")
        |> redirect(to: ~p"/log_in")
    end
  end

  defp handle_user_info(conn, access_token, link_intent) do
    case XAPI.fetch_user_info(access_token) do
      {:ok, x_user_data} ->
        if link_intent do
          handle_link(conn, x_user_data)
        else
          handle_user_lookup_or_create(conn, x_user_data)
        end

      {:error, _reason} ->
        Logger.error("X user info fetch failed")

        conn
        |> put_flash(:error, "Failed to retrieve your X profile. Please try again.")
        |> redirect(to: ~p"/log_in")
    end
  end

  defp handle_link(conn, x_user_data) do
    user = conn.assigns[:current_user]
    {conn, return_to} = pop_oauth_return_to(conn)

    if is_nil(user) do
      conn
      |> put_flash(:error, "Please log in before linking an X account.")
      |> redirect(to: ~p"/log_in")
    else
      author = YouCongress.Repo.preload(user, :author).author

      existing_author =
        Authors.get_author_by_twitter_id_str_or_username(
          x_user_data.twitter_id_str,
          x_user_data.twitter_username
        )

      case Authors.link_provider_identity(author, existing_author, %{
             twitter_id_str: x_user_data.twitter_id_str
           }) do
        {:ok, :linked} ->
          Track.event("Link X account", user)

          conn
          |> put_flash(:info, "X account linked.")
          |> redirect_after_link(return_to)

        {:ok, :already_linked} ->
          conn
          |> put_flash(:info, "X account is already linked.")
          |> redirect_after_link(return_to)

        {:error, :already_linked_elsewhere} ->
          conn
          |> put_flash(:error, "That X account is already linked to another YouCongress account.")
          |> redirect_after_link(return_to)

        {:error, :conflicting_identity} ->
          conn
          |> put_flash(:error, "Your account is already linked to a different X account.")
          |> redirect_after_link(return_to)

        {:error, changeset} ->
          Logger.error("Failed to link X account: #{inspect(changeset.errors)}")

          conn
          |> put_flash(:error, "Failed to link X account. Please try again.")
          |> redirect_after_link(return_to)
      end
    end
  end

  defp redirect_after_link(conn, return_to) do
    redirect(conn, to: return_to || ~p"/settings")
  end

  defp handle_user_lookup_or_create(conn, x_user_data) do
    %{twitter_id_str: twitter_id_str, twitter_username: twitter_username} = x_user_data

    # Look for existing author by twitter_id_str or twitter_username
    case Authors.get_author_by_twitter_id_str_or_username(twitter_id_str, twitter_username) do
      nil ->
        # No existing author - create new author and user
        create_new_author_and_user(conn, x_user_data)

      author ->
        # Author exists - check if user is linked
        case Accounts.get_user_by_author_id(author.id) do
          nil ->
            # Author exists but no user linked - create user and link to author
            create_user_for_existing_author(conn, author, x_user_data)

          user ->
            # Both author and user exist - log them in
            log_in_existing_user(conn, user)
        end
    end
  end

  defp create_new_author_and_user(conn, x_user_data) do
    author_attrs = build_author_attrs(x_user_data)
    # Don't set email here - user will provide it in the profile completion step
    user_attrs = %{}

    case Accounts.x_register_user(user_attrs, author_attrs) do
      {:ok, %{user: user}} ->
        Track.event("Register via X", user)

        conn = process_pending_actions(conn, user)
        {conn, return_to} = pop_oauth_return_to(conn)

        # Log in the user and redirect to sign_up to complete profile (add email)
        conn
        |> put_sign_up_return_to(return_to)
        |> UserAuth.log_in_user(user)

      {:error, :author, changeset, _} ->
        Logger.error("Failed to create author for X signup: #{inspect(changeset.errors)}")

        conn
        |> put_flash(:error, "Failed to create account. Please try again.")
        |> redirect(to: ~p"/log_in")

      {:error, :user, changeset, _} ->
        Logger.error("Failed to create user for X signup: #{inspect(changeset.errors)}")

        conn
        |> put_flash(:error, "Failed to create account. Please try again.")
        |> redirect(to: ~p"/log_in")
    end
  end

  defp create_user_for_existing_author(conn, author, x_user_data) do
    author_update_attrs = build_author_attrs(x_user_data)
    # Don't set email here - user will provide it in the profile completion step
    user_attrs = %{}

    case Accounts.x_register_user_with_existing_author(user_attrs, author, author_update_attrs) do
      {:ok, %{user: user}} ->
        Track.event("Register via X (existing author)", user)

        conn = process_pending_actions(conn, user)
        {conn, return_to} = pop_oauth_return_to(conn)

        # Log in the user and redirect to sign_up to complete profile (add email)
        conn
        |> put_sign_up_return_to(return_to)
        |> UserAuth.log_in_user(user)

      {:error, :author, changeset, _} ->
        Logger.error("Failed to update author for X signup: #{inspect(changeset.errors)}")

        conn
        |> put_flash(:error, "Failed to create account. Please try again.")
        |> redirect(to: ~p"/log_in")

      {:error, :user, changeset, _} ->
        Logger.error("Failed to create user for X signup: #{inspect(changeset.errors)}")

        conn
        |> put_flash(:error, "Failed to create account. Please try again.")
        |> redirect(to: ~p"/log_in")
    end
  end

  defp log_in_existing_user(conn, user) do
    Track.event("Login via X", user)

    conn = process_pending_actions(conn, user)
    {conn, return_to} = pop_oauth_return_to(conn)

    # Check if user needs to complete profile (no confirmed email)
    if user.email_confirmed_at do
      conn
      |> maybe_put_user_return_to(return_to)
      |> UserAuth.log_in_user(user)
    else
      conn
      |> put_sign_up_return_to(return_to)
      |> UserAuth.log_in_user(user)
    end
  end

  defp build_author_attrs(x_user_data) do
    attrs = %{
      twitter_id_str: x_user_data.twitter_id_str,
      twitter_username: x_user_data.twitter_username,
      name: x_user_data.name,
      profile_image_url: x_user_data.profile_image_url,
      description: x_user_data.description,
      followers_count: x_user_data.followers_count,
      friends_count: x_user_data.friends_count,
      verified: x_user_data.verified,
      location: Map.get(x_user_data, :location)
    }

    put_optional_author_attr(attrs, :google_id, Map.get(x_user_data, :google_id))
  end

  defp put_optional_author_attr(attrs, _field, nil), do: attrs
  defp put_optional_author_attr(attrs, field, value), do: Map.put(attrs, field, value)

  defp process_pending_actions(conn, user) do
    pending_json =
      get_session(conn, :oauth_pending_actions)
      |> YouCongress.PendingActions.without_voting_data()

    conn = delete_session(conn, :oauth_pending_actions)

    YouCongress.PendingActions.process(user, pending_json)

    conn
  end

  defp pop_oauth_return_to(conn) do
    return_to = get_session(conn, :oauth_return_to)
    {delete_session(conn, :oauth_return_to), ReturnTo.sanitize(return_to)}
  end

  defp maybe_put_user_return_to(conn, nil), do: conn

  defp maybe_put_user_return_to(conn, return_to) do
    put_session(conn, :user_return_to, return_to)
  end

  defp put_sign_up_return_to(conn, return_to) do
    put_session(conn, :user_return_to, ReturnTo.sign_up_path(return_to))
  end

  defp ensure_x_login_enabled(conn, _opts) do
    if FeatureFlags.enabled?(:log_in_with_x) do
      conn
    else
      conn
      |> put_flash(:error, "Log in with X is currently unavailable.")
      |> redirect(to: ~p"/log_in")
      |> halt()
    end
  end
end
