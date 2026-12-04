defmodule YouCongress.Repo.Migrations.AddAdultConfirmationToUsers do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :adult_confirmed_at, :naive_datetime
    end
  end
end
