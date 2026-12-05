defmodule YouCongress.E2E.MailAdapter do
  @moduledoc false
  use Swoosh.Adapter, required_config: []

  # Capture the actual delivered message, not a token manufactured by the test.
  # This adapter is compiled only in MIX_ENV=test and adds no HTTP test endpoints.
  @impl true
  def deliver(email, _config) do
    directory = Path.expand("tmp/playwright/mailbox")
    File.mkdir_p!(directory)

    for {_name, address} <- email.to do
      filename = :crypto.hash(:sha256, String.downcase(address)) |> Base.encode16(case: :lower)
      path = Path.join(directory, filename <> ".json")
      temporary = path <> ".#{System.unique_integer([:positive])}.tmp"

      File.write!(temporary, Jason.encode!(%{subject: email.subject, text: email.text_body}))
      File.rename!(temporary, path)
    end

    {:ok, %{id: "playwright"}}
  end
end
