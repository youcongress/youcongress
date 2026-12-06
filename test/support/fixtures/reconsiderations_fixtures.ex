defmodule YouCongress.ReconsiderationsFixtures do
  @moduledoc false
  import YouCongress.StatementsFixtures

  def reconsideration_fixture(user, attrs \\ %{}) do
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)

    attrs =
      Map.merge(
        %{
          "title" => "Reconsider #{System.unique_integer([:positive])}",
          "content_url" => "https://example.com/article",
          "content_type" => "article"
        },
        attrs
      )

    {:ok, reconsideration} =
      YouCongress.Reconsiderations.create_reconsideration(
        user,
        attrs,
        [statement_fixture().id],
        []
      )

    reconsideration
  end
end
