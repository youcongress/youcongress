defmodule YouCongress.Reconsiderations.GuestLimiter do
  @moduledoc "Per-node abuse protection with a new in-memory key every ten minutes."
  use GenServer

  @window 600_000
  @limit 20
  @max_keys 100_000

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def allowed?(ip, page_id, action) do
    # The server process only sees a keyed digest, never an address.
    key = :persistent_term.get(__MODULE__)
    digest = :crypto.mac(:hmac, :sha256, key, [ip, ":", to_string(page_id), ":", action])
    GenServer.call(__MODULE__, {:check, digest})
  end

  @impl true
  def init(_), do: {:ok, reset()}

  @impl true
  def handle_call({:check, key}, _, counts) do
    if map_size(counts) >= @max_keys and not Map.has_key?(counts, key) do
      {:reply, false, counts}
    else
      check(key, counts)
    end
  end

  defp check(key, counts) do
    n = min(Map.get(counts, key, 0) + 1, @limit + 1)
    {:reply, n <= @limit, Map.put(counts, key, n)}
  end

  @impl true
  def handle_info(:rotate, _counts), do: {:noreply, reset()}

  defp reset do
    :persistent_term.put(__MODULE__, :crypto.strong_rand_bytes(32))
    Process.send_after(self(), :rotate, @window)
    %{}
  end
end
