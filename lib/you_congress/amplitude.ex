defmodule YouCongress.Amplitude do
  @moduledoc """
  Retired integration. Compatibility functions discard old queued events,
  including events carrying a previous consent marker or a configured API key.
  """

  def enabled?, do: false

  def track_event(_event_type, _user_id, _properties \\ %{}, _opts \\ []), do: :ok
  def deliver_event(_event_type, _user_id, _properties \\ %{}, _opts \\ []), do: :ok
end
