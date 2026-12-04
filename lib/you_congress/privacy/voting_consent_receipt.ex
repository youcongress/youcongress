defmodule YouCongress.Privacy.VotingConsentReceipt do
  @moduledoc false
  use Ecto.Schema

  schema "voting_consent_receipts" do
    belongs_to :user, YouCongress.Accounts.User
    field :action, :string
    field :version, :string
    field :statement, :string
    timestamps(updated_at: false)
  end
end
