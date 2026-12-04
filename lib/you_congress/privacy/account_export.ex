defmodule YouCongress.Privacy.AccountExport do
  @moduledoc "Account-held data download; external-provider and other access requests use support."

  import Ecto.Query
  alias YouCongress.Accounts.User
  alias YouCongress.Repo

  # Explicit field lists prevent new credential or internal fields from silently
  # becoming downloadable. Session tokens, password hashes and API secrets are excluded.
  @user_fields ~w(id email phone_number email_confirmed_at adult_confirmed_at voting_consented_at voting_consent_version phone_number_confirmed_at
    phone_verification_prompt_dismissed_at newsletter_subscription_prompt_dismissed_at
    newsletter signup_method author_id inserted_at updated_at)a
  @profile_fields ~w(id name username twitter_id_str twitter_username google_id profile_image_url
    description location bio wikipedia_url wikidata country_id twin_enabled inserted_at updated_at)a

  @author_records [
    {:votes, YouCongress.Votes.Vote, :author_id,
     ~w(id statement_id answer direct origin opinion_id revision inserted_at updated_at)a},
    {:opinions, YouCongress.Opinions.Opinion, :author_id,
     ~w(id content source_url source_text date date_precision ancestry inserted_at updated_at)a},
    {:reconsider_responses, YouCongress.Reconsiderations.Response, :author_id,
     ~w(id reconsideration_id statement_id before_answer after_answer previous_vote inserted_at updated_at)a},
    {:reconsider_selections, YouCongress.Reconsiderations.DelegateSelection,
     :participant_author_id,
     ~w(id reconsideration_id delegate_author_id council_list_id created_membership inserted_at)a},
    {:recommendations, YouCongress.TrustNetwork.Recommendation, :author_id,
     ~w(id nominee_id scope reason source_url published inserted_at updated_at)a},
    {:delegations, YouCongress.Delegations.Delegation, :deleguee_id,
     ~w(id delegate_id inserted_at updated_at)a}
  ]

  @user_records [
    {:voting_consents, YouCongress.Privacy.VotingConsentReceipt, :user_id,
     ~w(id action version statement inserted_at)a},
    {:newsletter_consents, YouCongress.Newsletters.NewsletterConsent, :user_id,
     ~w(id email action source confirmed_at inserted_at)a},
    {:likes, YouCongress.Likes.Like, :user_id, ~w(id opinion_id inserted_at updated_at)a},
    {:api_keys, YouCongress.Accounts.ApiKey, :user_id,
     ~w(id name token_prefix scope inserted_at updated_at)a},
    {:pending_actions, YouCongress.PendingActions.PendingRegistrationAction, :user_id,
     ~w(id payload expires_at inserted_at updated_at)a}
  ]

  def build(%User{id: user_id}) do
    user = Repo.get!(User, user_id)
    author_ids = List.wrap(user.author_id)

    council =
      rows(
        YouCongress.Councils.Council,
        :author_id,
        author_ids,
        ~w(id digest onboarding_completed version inserted_at updated_at)a
      )

    lists =
      rows(
        YouCongress.Councils.PeopleList,
        :author_id,
        author_ids,
        ~w(id name slug public inserted_at updated_at)a
      )

    Map.merge(records(@user_records, [user.id]), records(@author_records, author_ids))
    |> Map.merge(%{
      format_version: 1,
      generated_at: DateTime.utc_now(),
      scope:
        "Account and participation data held in YouCongress. For a full access request, including provider-held data and other records, contact support@youcongress.org.",
      account: Map.take(user, @user_fields),
      profile: List.first(rows(YouCongress.Authors.Author, :id, author_ids, @profile_fields)),
      councils: council,
      council_assignments:
        rows(
          YouCongress.Councils.List,
          :council_id,
          Enum.map(council, & &1.id),
          ~w(id hall_id people_list_id position fallback inserted_at updated_at)a
        ),
      people_lists: lists,
      people_list_members:
        rows(
          YouCongress.Councils.PeopleListMember,
          :people_list_id,
          Enum.map(lists, & &1.id),
          ~w(id people_list_id author_id reason source_url position inserted_at updated_at)a
        )
    })
  end

  defp records(definitions, ids) do
    Map.new(definitions, fn {name, schema, owner_field, fields} ->
      {name, rows(schema, owner_field, ids, fields)}
    end)
  end

  defp rows(_schema, _owner_field, [], _fields), do: []

  defp rows(schema, owner_field, ids, fields) do
    Repo.all(
      from record in schema,
        where: field(record, ^owner_field) in ^ids,
        order_by: record.id,
        select: map(record, ^fields)
    )
  end
end
