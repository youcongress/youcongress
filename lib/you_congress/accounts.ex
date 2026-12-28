defmodule YouCongress.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias YouCongress.Repo

  alias YouCongress.Accounts.{ApiKey, User, UserToken, UserNotifier}
  alias YouCongress.Accounts.Permissions
  alias YouCongress.Authors.Author
  alias YouCongress.Countries
  alias YouCongress.Reconsiderations.Updates
  alias YouCongress.Workers.{AccountEmailWorker, NewUserSignupNotificationWorker}
  alias YouCongressWeb.Endpoint

  ## Database getters

  @doc """
  Gets a user by email.

  ## Examples

      iex> get_user_by_email("foo@example.com")
      %User{}

      iex> get_user_by_email("unknown@example.com")
      nil

  """
  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: User.normalize_email(email))
  end

  @doc """
  Gets a user by username.

  ## Examples

      iex> get_user_by_username("foo")
      %User{}

      iex> get_user_by_username("unknown")
      nil

  """
  def get_user_by_username(username) when is_binary(username) do
    query =
      from u in User,
        join: a in Author,
        on: u.author_id == a.id,
        where: a.twitter_username == ^username,
        select: u,
        preload: [author: a]

    Repo.one(query)
  end

  @doc """
  Gets a user by twitter id or username.

  ## Examples

      iex> get_user_by_twitter_id_or_username("123", "foo")
      %User{}

      iex> get_user_by_twitter_id_or_username("123", "unknown")
      nil

  """
  def get_user_by_twitter_id_str_or_username(nil, twitter_username),
    do: get_user_by_username(twitter_username)

  def get_user_by_twitter_id_str_or_username(twitter_id_str, twitter_username) do
    query =
      from u in User,
        join: a in Author,
        on: u.author_id == a.id,
        where: a.twitter_id_str == ^twitter_id_str,
        select: u,
        preload: [author: a]

    Repo.one(query) || get_user_by_username(twitter_username)
  end

  @doc """
  Gets a user by email and password.

  ## Examples

      iex> get_user_by_email_and_password("foo@example.com", "correct_password")
      %User{}

      iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: User.normalize_email(email))
    if User.valid_password?(user, password), do: user
  end

  @doc """
  Gets a single user.

  Raises `Ecto.NoResultsError` if the User does not exist.

  ## Examples

      iex> get_user!(123)
      %User{}

      iex> get_user!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user!(id), do: Repo.get!(User, id)

  def get_user(id), do: Repo.get(User, id)

  def get_user!(id, include: tables) do
    Repo.get!(User, id) |> Repo.preload(tables)
  end

  ## User registration

  @doc """
  Registers a user.

  ## Examples

      iex> register_user(%{field: value})
      {:ok, %User{}}

      iex> register_user(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def register_user(user_attrs, author_attrs \\ %{}) do
    author_attrs = Map.put(author_attrs, "twin_origin", false)
    user_attrs = Map.put(user_attrs, "signup_method", "email")

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:author, Author.changeset(%Author{}, author_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: author} ->
      User.password_registration_changeset(%User{}, Map.put(user_attrs, "author_id", author.id))
    end)
    |> enqueue_new_user_signup_notification()
    |> Repo.transaction()
  end

  @doc """
  Registers an email user without a password. The email must be verified before
  the account can be used.
  """
  def register_passwordless_user(user_attrs, author_attrs \\ %{}) do
    author_attrs = Map.put(author_attrs, "twin_origin", false)
    user_attrs = Map.put(user_attrs, "signup_method", "email")

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:author, Author.changeset(%Author{}, author_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: author} ->
      User.passwordless_registration_changeset(
        %User{},
        Map.put(user_attrs, "author_id", author.id)
      )
    end)
    |> enqueue_new_user_signup_notification()
    |> Repo.transaction()
  end

  def x_register_user(user_attrs, author_attrs \\ %{}) do
    author_attrs = Map.put(author_attrs, :twin_origin, false)
    user_attrs = Map.put(user_attrs, "signup_method", "x")

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:author, Author.changeset(%Author{}, author_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: author} ->
      User.twitter_registration_changeset(%User{}, Map.put(user_attrs, "author_id", author.id))
    end)
    |> Repo.transaction()
  end

  @doc """
  Creates a new user linked to an existing author for X signup.
  Also updates the author with the latest X profile data and sets twin_origin to false.
  """
  def x_register_user_with_existing_author(user_attrs, %Author{} = author, author_update_attrs) do
    author_update_attrs = Map.put(author_update_attrs, :twin_origin, false)
    user_attrs = Map.put(user_attrs, "signup_method", "x")

    Ecto.Multi.new()
    |> Ecto.Multi.update(:author, Author.changeset(author, author_update_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: updated_author} ->
      User.twitter_registration_changeset(
        %User{},
        Map.put(user_attrs, "author_id", updated_author.id)
      )
    end)
    |> Repo.transaction()
  end

  @doc """
  Registers a new user via Google OAuth.
  Creates a new author and user in a single transaction.
  """
  def google_register_user(user_attrs, author_attrs \\ %{}) do
    author_attrs = Map.put(author_attrs, :twin_origin, false)
    user_attrs = user_attrs |> stringify_keys() |> Map.put("signup_method", "google")

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:author, Author.changeset(%Author{}, author_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: author} ->
      User.google_registration_changeset(%User{}, Map.put(user_attrs, "author_id", author.id))
    end)
    |> enqueue_new_user_signup_notification()
    |> Repo.transaction()
  end

  @doc """
  Creates a new user linked to an existing author for Google signup.
  Also updates the author with the latest Google profile data and sets twin_origin to false.
  """
  def google_register_user_with_existing_author(
        user_attrs,
        %Author{} = author,
        author_update_attrs
      ) do
    author_update_attrs = Map.put(author_update_attrs, :twin_origin, false)
    user_attrs = user_attrs |> stringify_keys() |> Map.put("signup_method", "google")

    Ecto.Multi.new()
    |> Ecto.Multi.update(:author, Author.changeset(author, author_update_attrs))
    |> Ecto.Multi.insert(:user, fn %{author: updated_author} ->
      User.google_registration_changeset(
        %User{},
        Map.put(user_attrs, "author_id", updated_author.id)
      )
    end)
    |> enqueue_new_user_signup_notification()
    |> Repo.transaction()
  end

  @doc """
  Completes an X signup by saving the user's email and confirmed display name.
  The signup notification is stored in the same transaction as those changes.
  """
  def complete_x_user_profile(%User{} = user, email, name) do
    user = Repo.preload(user, :author)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.x_profile_email_changeset(user, %{email: email}))
    |> Ecto.Multi.update(:author, Author.changeset(user.author, %{name: name}))
    |> enqueue_new_user_signup_notification()
    |> Repo.transaction()
    |> case do
      {:ok, %{user: updated_user}} -> {:ok, Repo.preload(updated_user, :author, force: true)}
      {:error, _operation, changeset, _changes} -> {:error, changeset}
    end
  end

  defp enqueue_new_user_signup_notification(multi) do
    Oban.insert(multi, :new_user_signup_notification, fn %{user: _user, author: author} ->
      NewUserSignupNotificationWorker.new(%{
        "name" => author.name || "Not provided",
        "profile_url" => profile_url(author)
      })
    end)
  end

  defp profile_url(%Author{twitter_username: username})
       when is_binary(username) and username != "" do
    Endpoint.url() <> "/x/" <> username
  end

  defp profile_url(%Author{id: author_id}), do: Endpoint.url() <> "/a/#{author_id}"

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), v} end)
  end

  @doc """
  Gets a user by author_id.
  """
  def get_user_by_author_id(author_id) do
    Repo.get_by(User, author_id: author_id)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking user changes.

  ## Examples

      iex> change_user_registration(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_registration(%User{} = user, attrs \\ %{}) do
    User.password_registration_changeset(user, attrs, hash_password: false, validate_email: false)
  end

  def change_passwordless_registration(%User{} = user, attrs \\ %{}) do
    User.passwordless_registration_changeset(user, attrs, validate_email: false)
  end

  ## Settings

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user email.

  ## Examples

      iex> change_user_email(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_email(user, attrs \\ %{}) do
    User.email_changeset(user, attrs, validate_email: false)
  end

  def change_user_phone_number(user, attrs \\ %{}) do
    User.phone_number_changeset(user, attrs)
  end

  @doc """
  Emulates that the email will change without actually changing
  it in the database.

  ## Examples

      iex> apply_user_email(user, "valid password", %{email: ...})
      {:ok, %User{}}

      iex> apply_user_email(user, "invalid password", %{email: ...})
      {:error, %Ecto.Changeset{}}

  """
  def apply_user_email(user, password, attrs) do
    user
    |> User.email_changeset(attrs)
    |> User.validate_current_password(password)
    |> Ecto.Changeset.apply_action(:update)
  end

  def update_user_phone_number(user, phone_number) do
    user
    |> User.phone_number_changeset(%{"phone_number" => phone_number})
    |> reset_phone_confirmation_on_change()
    |> Repo.update()
    |> notify_verification_change(user)
  end

  def update_login_with_x(%User{} = user, attrs) do
    user
    |> User.login_with_x_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates the email for an X user completing their profile.
  """
  def update_x_user_email(%User{} = user, email) do
    changeset =
      user
      |> User.x_profile_email_changeset(%{email: email})

    case Repo.update(changeset) do
      {:ok, user} -> {:ok, Repo.preload(user, :author)}
      error -> error
    end
  end

  @doc """
  Updates the user email using the given token.
  If the token matches, the user email is updated and the token is deleted.
  The confirmed_at date is also updated to the current time.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
         %UserToken{sent_to: email} <- Repo.one(query),
         {:ok, _} <- Repo.transaction(user_email_multi(user, email, context)) do
      :ok
    else
      _ -> :error
    end
  end

  def welcome_update(%User{} = user, attrs) do
    user
    |> User.welcome_changeset(attrs)
    |> Repo.update()
  end

  def account_completion_prompt(%User{} = user) do
    cond do
      is_nil(user.phone_number_confirmed_at) &&
          is_nil(user.phone_verification_prompt_dismissed_at) ->
        :phone

      !user.newsletter && is_nil(user.newsletter_subscription_prompt_dismissed_at) ->
        :newsletter

      true ->
        nil
    end
  end

  def account_completion_prompt(_user), do: nil

  def dismiss_phone_verification_prompt(%User{} = user) do
    dismiss_account_completion_prompt(user, :phone_verification_prompt_dismissed_at)
  end

  def dismiss_newsletter_subscription_prompt(%User{} = user) do
    dismiss_account_completion_prompt(user, :newsletter_subscription_prompt_dismissed_at)
  end

  defp dismiss_account_completion_prompt(%User{} = user, field) do
    dismissed_at = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    user
    |> User.account_completion_prompt_changeset(%{field => dismissed_at})
    |> Repo.update()
  end

  defp user_email_multi(user, email, context) do
    changeset =
      user
      |> User.email_changeset(%{email: email})
      |> User.email_confirm_changeset()

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, [context]))
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/settings/confirm_email/#{&1})")
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    Repo.insert!(user_token)
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user password.

  ## Examples

      iex> change_user_password(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_password(user, attrs \\ %{}) do
    User.password_changeset(user, attrs, hash_password: false)
  end

  @doc """
  Updates the user password.

  ## Examples

      iex> update_user_password(user, "valid password", %{password: ...})
      {:ok, %User{}}

      iex> update_user_password(user, "invalid password", %{password: ...})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_password(user, password, attrs) do
    changeset =
      user
      |> User.password_changeset(attrs)
      |> User.validate_current_password(password)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, :all))
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user}} -> {:ok, user}
      {:error, :user, changeset, _} -> {:error, changeset}
    end
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Generates a login token that can be exchanged for a session later.
  """
  def generate_live_login_token(%User{} = user) do
    {token, user_token} = UserToken.build_live_login_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Consumes a live login token and returns the associated user.
  """
  def consume_live_login_token(token) do
    with {:ok, query} <- UserToken.verify_live_login_token_query(token),
         {token_record, %User{} = user} <- Repo.one(query) do
      Repo.delete!(token_record)
      {:ok, user}
    else
      _ -> :error
    end
  end

  @doc """
  Delivers a short-lived, one-time link that can be exchanged for a session.
  Only the newest magic link for a user remains valid.
  """
  def deliver_user_magic_login_instructions(%User{} = user, magic_login_url_fun)
      when is_function(magic_login_url_fun, 1) do
    deliver_user_magic_link(user, magic_login_url_fun, :login)
  end

  @doc """
  Delivers a short-lived, one-time email confirmation link for a new account.
  Following the link also signs the user in.
  """
  def deliver_user_registration_magic_link_instructions(
        %User{} = user,
        magic_login_url_fun,
        opts \\ []
      )
      when is_function(magic_login_url_fun, 1) do
    deliver_user_magic_link(user, magic_login_url_fun, {:registration, opts})
  end

  # Shared by email links and the same-tab flow after successful code verification.
  def issue_magic_login_token(%User{} = user) do
    Repo.delete_all(UserToken.user_and_contexts_query(user, ["magic_login"]))
    {encoded_token, user_token} = UserToken.build_magic_login_token(user)
    Repo.insert!(user_token)

    encoded_token
  end

  defp deliver_user_magic_link(user, magic_login_url_fun, email_kind) do
    encoded_token = issue_magic_login_token(user)
    url = magic_login_url_fun.(encoded_token)

    case email_kind do
      :login ->
        UserNotifier.deliver_magic_login_instructions(user, url)

      {:registration, opts} ->
        UserNotifier.deliver_registration_magic_link_instructions(user, url, opts)
    end
  end

  @doc """
  Consumes a one-time magic login token. Using the link also confirms that the
  user controls the email address.
  """
  def consume_magic_login_token(token) when is_binary(token) do
    with {:ok, query} <- UserToken.verify_magic_login_token_query(token),
         {:ok, %User{} = user} <-
           Repo.transaction(fn -> consume_magic_login_token_in_transaction(query) end) do
      _ = YouCongress.PendingActions.process_staged(user)
      {:ok, user}
    else
      _ -> :error
    end
  end

  defp consume_magic_login_token_in_transaction(query) do
    case Repo.one(query) do
      {%UserToken{} = token_record, %User{} = user} ->
        Repo.delete!(token_record)

        if user.email_confirmed_at do
          user
        else
          confirmed_user = Repo.update!(User.email_confirm_changeset(user))
          Repo.delete_all(UserToken.user_and_contexts_query(user, ["confirm"]))
          confirmed_user
        end

      nil ->
        Repo.rollback(:invalid_or_expired_token)
    end
  end

  @doc """
  Gets the user with the given signed token.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)

    Repo.one(query)
    |> Repo.preload(:author)
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(UserToken.token_and_context_query(token, "session"))
    :ok
  end

  ## Confirmation

  @doc ~S"""
  Delivers a six-digit confirmation code to the given user.

  ## Examples

      iex> deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))
      {:ok, %{to: ..., body: ...}}

      iex> deliver_user_confirmation_instructions(confirmed_user, &url(~p"/users/confirm/#{&1}"))
      {:error, :already_confirmed}

  """
  def deliver_user_confirmation_instructions(%User{} = user, confirmation_url_fun)
      when is_function(confirmation_url_fun, 1) do
    _ = confirmation_url_fun

    if user.email_confirmed_at do
      {:error, :already_confirmed}
    else
      Repo.delete_all(UserToken.user_and_contexts_query(user, ["confirm"]))
      {code, user_token} = UserToken.build_confirmation_code(user)
      Repo.insert!(user_token)
      UserNotifier.deliver_confirmation_instructions(user, code)
    end
  end

  @doc """
  Confirms a user using a six-digit verification code.
  """
  def confirm_user_with_code(%User{} = user, code) when is_binary(code) do
    if user.email_confirmed_at do
      {:error, :already_confirmed}
    else
      do_confirm_user_with_code(user, code)
    end
  end

  defp do_confirm_user_with_code(user, code) do
    with {:ok, _token} <- fetch_active_confirmation_token(user, code),
         {:ok, %{user: confirmed_user}} <- Repo.transaction(confirm_user_multi(user)) do
      _ = YouCongress.PendingActions.process_staged(confirmed_user)
      notify_verification_change({:ok, confirmed_user}, user)
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_code}
    end
  end

  defp confirm_user_multi(user) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.email_confirm_changeset(user))
    |> Ecto.Multi.delete_all(:tokens, UserToken.user_and_contexts_query(user, ["confirm"]))
  end

  defp fetch_active_confirmation_token(user, code) do
    hashed_code = UserToken.hash_token(code)

    token_query =
      from token in UserToken.token_and_context_query(hashed_code, "confirm"),
        where: token.user_id == ^user.id

    case Repo.one(token_query) do
      nil ->
        {:error, :invalid_code}

      token ->
        max_age_seconds = UserToken.confirm_validity_in_days() * 86_400
        age_seconds = NaiveDateTime.diff(NaiveDateTime.utc_now(), token.inserted_at, :second)

        if age_seconds < max_age_seconds do
          {:ok, token}
        else
          {:error, :expired}
        end
    end
  end

  ## Reset password

  @doc ~S"""
  Delivers the reset password email to the given user.

  ## Examples

      iex> deliver_user_reset_password_instructions(user, &url(~p"/reset_password/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_reset_password_instructions(%User{} = user, reset_password_url_fun)
      when is_function(reset_password_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "reset_password")
    Repo.insert!(user_token)
    UserNotifier.deliver_reset_password_instructions(user, reset_password_url_fun.(encoded_token))
  end

  @doc """
  Enqueues a public account email request without first disclosing whether the
  normalized address belongs to an account. The worker performs the lookup.
  """
  def enqueue_account_email(kind, email, opts \\ [])
      when kind in [:magic_login, :registration, :password_reset] and is_binary(email) do
    args = %{
      "kind" => Atom.to_string(kind),
      "email" => User.normalize_email(String.trim(email)),
      "return_to" => opts[:return_to]
    }

    args
    |> AccountEmailWorker.new()
    |> Oban.insert()
  end

  @doc """
  Gets the user by reset password token.

  ## Examples

      iex> get_user_by_reset_password_token("validtoken")
      %User{}

      iex> get_user_by_reset_password_token("invalidtoken")
      nil

  """
  def get_user_by_reset_password_token(token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "reset_password"),
         %User{} = user <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Atomically validates and consumes a reset-password token while updating the
  password. A token that expired or was consumed after the form mounted cannot
  authorize the update.
  """
  def reset_user_password(token, attrs) when is_binary(token) do
    case UserToken.verify_reset_password_token_query(token) do
      {:ok, query} -> reset_user_password_transaction(query, attrs)
      :error -> {:error, :invalid_token}
    end
  end

  defp reset_user_password_transaction(query, attrs) do
    Repo.transaction(fn -> reset_user_password_in_transaction(query, attrs) end)
    |> case do
      {:ok, user} -> {:ok, user}
      {:error, {:changeset, changeset}} -> {:error, changeset}
      {:error, :invalid_token} -> {:error, :invalid_token}
    end
  end

  defp reset_user_password_in_transaction(query, attrs) do
    case Repo.one(query) do
      {%UserToken{}, %User{} = user} -> update_password_and_consume_tokens(user, attrs)
      nil -> Repo.rollback(:invalid_token)
    end
  end

  defp update_password_and_consume_tokens(user, attrs) do
    case Repo.update(User.password_changeset(user, attrs)) do
      {:ok, updated_user} ->
        Repo.delete_all(UserToken.user_and_contexts_query(user, :all))
        updated_user

      {:error, changeset} ->
        Repo.rollback({:changeset, changeset})
    end
  end

  def update_role(user, role) do
    Repo.transaction(fn ->
      current_user =
        from(user in User, where: user.id == ^user.id, lock: "FOR UPDATE")
        |> Repo.one!()

      case Repo.update(User.role_changeset(current_user, %{role: role})) do
        {:ok, updated_user} ->
          session_tokens = invalidate_sessions_if_role_changed(current_user, updated_user)

          {updated_user, session_tokens}

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, {updated_user, session_tokens}} ->
        Enum.each(session_tokens, fn token ->
          YouCongressWeb.Endpoint.broadcast(
            "users_sessions:#{Base.url_encode64(token)}",
            "disconnect",
            %{}
          )
        end)

        {:ok, updated_user}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp invalidate_sessions_if_role_changed(%{role: role}, %{role: role}), do: []

  defp invalidate_sessions_if_role_changed(_current_user, updated_user) do
    tokens =
      from(token in UserToken,
        where: token.user_id == ^updated_user.id and token.context == "session",
        select: token.token
      )
      |> Repo.all()

    Repo.delete_all(
      from(token in UserToken,
        where: token.user_id == ^updated_user.id and token.context == "session"
      )
    )

    if Permissions.blocked?(updated_user) do
      Repo.delete_all(from(api_key in ApiKey, where: api_key.user_id == ^updated_user.id))
    end

    tokens
  end

  def admin?(%User{role: "admin"}), do: true
  def admin?(_), do: false

  def in_waiting_list?(%User{role: "waiting_list"}), do: true
  def in_waiting_list?(_), do: false

  def count, do: Repo.aggregate(User, :count, :id)

  @doc """
  Confirms a user's email.

  ## Examples

      iex> confirm_user_email(user)
      {:ok, %User{}}

      iex> confirm_user_email(invalid_user)
      {:error, %Ecto.Changeset{}}

  """
  def confirm_user_email(%User{} = user) do
    changeset = User.email_confirm_changeset(user)

    case Repo.update(changeset) do
      {:ok, confirmed_user} = result ->
        _ = YouCongress.PendingActions.process_staged(confirmed_user)
        notify_verification_change(result, user)

      {:error, _changeset} = error ->
        error
    end
  end

  @doc """
  Confirms a user's phone number.

  ## Examples

      iex> confirm_user_phone(user)
      {:ok, %User{}}

      iex> confirm_user_phone(invalid_user)
      {:error, %Ecto.Changeset{}}

  """
  def confirm_user_phone(%User{} = user) do
    country = Countries.get_country_by_phone_number(user.phone_number)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.phone_number_confirm_changeset(user))
    |> maybe_update_phone_verified_author_country(user, country)
    |> Repo.transaction()
    |> case do
      {:ok, %{user: confirmed}} -> notify_verification_change({:ok, confirmed}, user)
      {:error, _operation, changeset, _changes} -> {:error, changeset}
    end
  end

  defp notify_verification_change({:ok, updated} = result, previous) do
    if updated.phone_number_confirmed_at != previous.phone_number_confirmed_at or
         updated.email_confirmed_at != previous.email_confirmed_at do
      Updates.verification_changed(updated.author_id)
    end

    result
  end

  defp notify_verification_change(error, _previous), do: error

  ## API keys

  def list_api_keys_for_user(nil), do: []

  def list_api_keys_for_user(%User{id: user_id}) do
    ApiKey
    |> where(user_id: ^user_id)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  def change_api_key(attrs \\ %{}) do
    ApiKey.creation_changeset(%ApiKey{}, attrs)
  end

  def create_api_key_for_user(nil, _attrs), do: {:error, :unauthorized}

  def create_api_key_for_user(%User{} = user, attrs) do
    token = generate_api_key()
    attrs = Map.put(attrs, "token", token)

    user
    |> Ecto.build_assoc(:api_keys)
    |> ApiKey.creation_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, api_key} -> {:ok, %{api_key | token: token}}
      error -> error
    end
  end

  @doc "Revokes an API key only when it belongs to the requesting user."
  def revoke_api_key_for_user(nil, _api_key_id), do: {:error, :unauthorized}

  def revoke_api_key_for_user(%User{id: user_id}, api_key_id) when is_integer(api_key_id) do
    from(api_key in ApiKey, where: api_key.id == ^api_key_id and api_key.user_id == ^user_id)
    |> Repo.delete_all()
    |> case do
      {1, _} -> :ok
      {0, _} -> {:error, :not_found}
    end
  end

  def revoke_api_key_for_user(%User{}, _api_key_id), do: {:error, :not_found}

  @doc """
  Fetches the user that owns the provided API key token.

  Returns `{:ok, user}` when the token exists or an error tuple otherwise.
  """
  @spec get_user_by_api_key(String.t() | nil, Keyword.t()) ::
          {:ok, User.t()} | {:error, :missing_api_key | :invalid_api_key | :insufficient_scope}
  def get_user_by_api_key(token, opts \\ [])
  def get_user_by_api_key(nil, _opts), do: {:error, :missing_api_key}
  def get_user_by_api_key("", _opts), do: {:error, :missing_api_key}

  def get_user_by_api_key(token, opts) when is_binary(token) do
    cleaned_token = String.trim(token)

    if cleaned_token == "" do
      {:error, :missing_api_key}
    else
      token_hash = ApiKey.hash_token(cleaned_token)

      query =
        from api_key in ApiKey,
          where: api_key.token_hash == ^token_hash,
          preload: [:user]

      case Repo.one(query) do
        %ApiKey{user: %User{} = user} = api_key ->
          cond do
            Permissions.blocked?(user) ->
              {:error, :invalid_api_key}

            !adult_confirmed?(user) ->
              {:error, :invalid_api_key}

            !api_key_scope_allows?(api_key.scope, opts[:required_scope]) ->
              {:error, :insufficient_scope}

            true ->
              {:ok, user}
          end

        _ ->
          {:error, :invalid_api_key}
      end
    end
  end

  defp api_key_scope_allows?(_scope, nil), do: true
  defp api_key_scope_allows?(:write, _required_scope), do: true

  defp api_key_scope_allows?(:read, required_scope) when required_scope in [:read, "read"],
    do: true

  defp api_key_scope_allows?(_scope, _required_scope), do: false

  defp generate_api_key do
    32
    |> :crypto.strong_rand_bytes()
    |> Base.url_encode64(padding: false)
  end

  defp reset_phone_confirmation_on_change(changeset) do
    case Ecto.Changeset.get_change(changeset, :phone_number) do
      nil -> changeset
      _phone_number -> Ecto.Changeset.put_change(changeset, :phone_number_confirmed_at, nil)
    end
  end

  defp maybe_update_phone_verified_author_country(multi, %User{} = user, country) do
    if phone_number_present?(user.phone_number) && user.author_id do
      Ecto.Multi.run(multi, :author, fn repo, _changes ->
        case repo.get(Author, user.author_id) do
          nil ->
            {:ok, nil}

          %Author{} = author ->
            attrs = %{country_id: country && country.id, location: nil}

            author
            |> Author.changeset(attrs)
            |> repo.update()
        end
      end)
    else
      multi
    end
  end

  defp phone_number_present?(phone_number) when is_binary(phone_number) do
    String.trim(phone_number) != ""
  end

  defp phone_number_present?(_), do: false

  @doc "Records an explicit 18-or-over self-declaration, not identity verification or GDPR consent."
  def confirm_adult_eligibility(%User{id: id}, true) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    from(user in User, where: user.id == ^id and is_nil(user.adult_confirmed_at))
    |> Repo.update_all(set: [adult_confirmed_at: now])

    {:ok, Repo.get!(User, id)}
  end

  def confirm_adult_eligibility(%User{}, _), do: {:error, :confirmation_required}

  def adult_confirmed?(%User{adult_confirmed_at: %NaiveDateTime{}}), do: true
  def adult_confirmed?(_), do: false

  def sign_up_complete?(user) do
    # All users need to have email, X users and newer users must confirm it
    has_email?(user) && (first_users?(user) || confirmed?(user))
  end

  # User must have an email set
  defp has_email?(%User{email: nil}), do: false
  defp has_email?(%User{email: ""}), do: false
  defp has_email?(_), do: true

  # The first users with passwords are not required to confirm email or phone for now
  # X users (no password) must still confirm their email
  defp first_users?(%User{id: id, hashed_password: hashed_password})
       when id <= 45 and not is_nil(hashed_password),
       do: true

  defp first_users?(_), do: false

  # All others need to have email and confirm it (phone verification is optional)
  defp confirmed?(%User{email_confirmed_at: nil}), do: false
  defp confirmed?(_), do: true
end
