defmodule YouCongress.Track do
  @moduledoc "Retired product analytics; retained for callers and already queued jobs."

  def event(_event_type, _current_user), do: :ok
  def track_now(_event_type, _user_id, _author_id, _consent \\ false), do: :ok

  def format_user_identifier(user_id), do: "user_id:#{user_id}"
  def amplitude_user_id(user_id, _author_id), do: format_user_identifier(user_id)
end
