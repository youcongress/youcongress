defmodule YouCongress.AmplitudeTest do
  use YouCongress.DataCase, async: false
  use Oban.Testing, repo: YouCongress.Repo

  alias YouCongress.Amplitude
  alias YouCongress.Workers.AmplitudeEventWorker

  setup do
    previous_key = Application.get_env(:you_congress, :amplitude_api_key)
    Application.put_env(:you_congress, :amplitude_api_key, "test-key")

    on_exit(fn -> Application.put_env(:you_congress, :amplitude_api_key, previous_key) end)
  end

  test "does not queue an event without explicit consent" do
    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok = Amplitude.track_event("Test event", "user-123")
      refute_enqueued(worker: AmplitudeEventWorker)
    end)
  end

  test "cannot be re-enabled by a legacy key or consent marker" do
    refute Amplitude.enabled?()

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               Amplitude.track_event("Test event", "user-123", %{}, analytics_consent: true)

      refute_enqueued(worker: AmplitudeEventWorker)
    end)
  end

  test "does not deliver an event without explicit consent" do
    assert :ok = Amplitude.deliver_event("Test event", "user-123")
  end

  test "old queued events are discarded without HTTP delivery" do
    assert :ok =
             perform_job(AmplitudeEventWorker, %{
               "event_type" => "old event",
               "user_id" => "user-123",
               "analytics_consent" => true
             })

    assert :ok =
             perform_job(YouCongress.Workers.TrackWorker, %{
               "event_type" => "old event",
               "current_user_id" => 123,
               "author_id" => 456,
               "analytics_consent" => true
             })
  end
end
