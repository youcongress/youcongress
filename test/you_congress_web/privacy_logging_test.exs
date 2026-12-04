defmodule YouCongressWeb.PrivacyLoggingTest do
  use ExUnit.Case, async: true

  test "Phoenix redacts every parameter, including newly introduced sensitive fields" do
    params = %{
      "answer" => "against",
      "response" => %{"before" => "for", "after" => "against"},
      "council" => %{"members" => [123]},
      "pending_actions" => ~s({"votes":{"123":"for"}}),
      "email" => "private@example.org",
      "code" => "oauth-secret",
      "future_sensitive_field" => "private"
    }

    filtered = Phoenix.Logger.filter_values(params)

    assert filtered == %{
             "answer" => "[FILTERED]",
             "response" => %{"before" => "[FILTERED]", "after" => "[FILTERED]"},
             "council" => %{"members" => ["[FILTERED]"]},
             "pending_actions" => "[FILTERED]",
             "email" => "[FILTERED]",
             "code" => "[FILTERED]",
             "future_sensitive_field" => "[FILTERED]"
           }
  end

  test "AppSignal does not collect request parameters, sessions or headers" do
    config = Application.fetch_env!(:appsignal, :config)
    refute config[:send_params]
    refute config[:send_session_data]
    assert config[:request_headers] == []
  end
end
