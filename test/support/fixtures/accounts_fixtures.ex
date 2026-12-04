defmodule YouCongress.AccountsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `YouCongress.Accounts` context.
  """

  def unique_user_email, do: "user#{System.unique_integer()}@example.com"
  def valid_user_password, do: "hello world!"

  def valid_user_attributes(attrs \\ %{}) do
    attrs
    |> ensure_keys_are_strings()
    |> Enum.into(%{
      "email" => unique_user_email(),
      "password" => valid_user_password()
    })
  end

  @spec ensure_keys_are_strings(map) :: map
  defp ensure_keys_are_strings(attrs) do
    Enum.map(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  def user_fixture(attrs \\ %{}, author_attrs \\ nil, confirm_email_and_phone_number? \\ true) do
    author_attrs =
      author_attrs ||
        %{
          name: Faker.Person.name(),
          twitter_username: "#{Faker.Internet.user_name()}#{System.unique_integer()}",
          bio: Faker.Lorem.sentence(),
          wikipedia_url:
            "https://en.wikipedia.org/wiki/#{Faker.Internet.user_name()}#{System.unique_integer()}",
          twin_origin: false
        }

    {:ok, %{user: user}} =
      attrs
      |> valid_user_attributes()
      |> YouCongress.Accounts.x_register_user(author_attrs)

    user = user |> maybe_confirm_adult(attrs) |> maybe_enable_voting(attrs)

    if confirm_email_and_phone_number? do
      {:ok, user} = YouCongress.Accounts.confirm_user_email(user)
      {:ok, user} = YouCongress.Accounts.confirm_user_phone(user)

      user
    else
      user
    end
  end

  def admin_fixture(attrs \\ %{}, author_attrs \\ %{}) do
    {:ok, user} =
      attrs
      |> user_fixture(author_attrs)
      |> YouCongress.Accounts.update_role("admin")

    user
  end

  def google_user_fixture(
        attrs \\ %{},
        author_attrs \\ nil,
        confirm_email_and_phone_number? \\ true
      ) do
    author_attrs =
      author_attrs ||
        %{
          name: Faker.Person.name(),
          google_id: "google_#{System.unique_integer()}",
          bio: Faker.Lorem.sentence(),
          twin_origin: false
        }

    user_attrs =
      attrs
      |> ensure_keys_are_strings()
      |> Enum.into(%{"email" => unique_user_email()})

    {:ok, %{user: user}} =
      YouCongress.Accounts.google_register_user(user_attrs, author_attrs)

    user = user |> maybe_confirm_adult(attrs) |> maybe_enable_voting(attrs)

    if confirm_email_and_phone_number? do
      {:ok, user} = YouCongress.Accounts.confirm_user_email(user)
      {:ok, user} = YouCongress.Accounts.confirm_user_phone(user)

      user
    else
      user
    end
  end

  defp maybe_confirm_adult(user, attrs) do
    if Map.get(attrs, :adult_confirmed_at, Map.get(attrs, "adult_confirmed_at", true)) do
      {:ok, user} = YouCongress.Accounts.confirm_adult_eligibility(user, true)
      user
    else
      user
    end
  end

  # Ordinary fixtures represent established participants; fresh-consent tests
  # explicitly request voting_consented_at: nil. Production has no backfill.
  defp maybe_enable_voting(user, attrs) do
    if Map.get(attrs, :voting_consented_at, Map.get(attrs, "voting_consented_at", true)) do
      user
      |> Ecto.Changeset.change(
        voting_consented_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
        voting_consent_version: YouCongress.Privacy.VotingConsent.version()
      )
      |> YouCongress.Repo.update!()
    else
      user
    end
  end

  def extract_user_token(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def extract_confirmation_code(fun) do
    {:ok, captured_email} = fun.(fn _ -> "" end)

    case Regex.run(~r/code is:\s*(\d{6})/i, captured_email.text_body) do
      [_, code] -> code
      _ -> raise "Confirmation code not found in email"
    end
  end
end
