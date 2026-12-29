defmodule YouCongress.Reconsiderations.Guest do
  @moduledoc """
  One counter map per page. The only copy of an editable guest submission is
  the authenticated, encrypted receipt held by the browser. Unlinked digests
  protect against lost HTTP replies and double spending across application nodes.
  """
  import Ecto.Query
  alias YouCongress.Reconsiderations
  alias YouCongress.Reconsiderations.Updates
  alias YouCongress.Repo
  alias YouCongressWeb.Endpoint

  @salt "reconsider-guest-v1"
  @day 86_400
  @lifetime 30 * @day
  @choices ~w(for against abstain)

  # Keep existing receipts and retries valid until the page is reset.
  defp salt(0), do: @salt
  defp salt(version), do: "#{@salt}:#{version}"

  def counters(page_id) do
    Repo.one(
      from(g in "reconsideration_guest_totals",
        where: g.reconsideration_id == ^page_id,
        select: g.counters
      ),
      log: false
    ) || %{}
  end

  def transitions(counters, statement_id) do
    for before <- @choices,
        current <- @choices,
        n = Map.get(counters, "#{statement_id}:#{before}:#{current}", 0),
        n > 0 do
      %{
        statement_id: statement_id,
        before_answer: String.to_existing_atom(before),
        after_answer: String.to_existing_atom(current),
        count: n
      }
    end
  end

  def save(page, answers, request_id, time, previous \\ nil) do
    with {:ok, _} <- Ecto.UUID.cast(request_id),
         true <- is_integer(time) and abs(System.system_time(:second) - time) <= 600,
         {:ok, choices} <- validate(page, answers),
         {:ok, old} <- decode(page.id, previous, page.results_version) do
      # Repeating the exact same request returns a receipt with the same
      # redemption key. Changing any input cannot mint a second refund.
      data = :erlang.term_to_binary({page.id, choices, request_id, time, old && old.nonce})
      salt = salt(page.results_version)
      nonce = :crypto.mac(:hmac, :sha256, Endpoint.config(:secret_key_base), [salt, data])
      receipt = %{page_id: page.id, choices: choices, nonce: nonce}

      Repo.transaction(
        fn ->
          Reconsiderations.lock_results!(page.id, page.results_version)
          record_once(receipt, old)

          if spent?(nonce), do: Repo.rollback(:spent)
          Phoenix.Token.encrypt(Endpoint, salt, receipt, signed_at: time, max_age: @lifetime)
        end,
        log: false
      )
      |> Updates.results_changed(page.id)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_answers}
    end
  end

  defp record_once(receipt, old) do
    if mark_once("save", receipt.nonce, 2) do
      if old, do: spend(old)
      apply_delta(receipt.page_id, old && old.choices, receipt.choices)
      unless old, do: YouCongress.Reconsiderations.Counts.increment(receipt.page_id, "saved")
    end
  end

  defp validate(page, answers) when is_map(answers) do
    ids = Enum.map(page.reconsideration_statements, &to_string(&1.statement_id))

    if ids != [] and length(ids) == map_size(answers) and Enum.all?(ids, &valid?(answers[&1])) do
      {:ok, answers}
    else
      {:error, :invalid_answers}
    end
  end

  defp validate(_, _), do: {:error, :invalid_answers}

  defp valid?(%{"before" => before, "after" => current} = answer),
    do: map_size(answer) == 2 and before in @choices and current in @choices

  defp valid?(_), do: false

  defp decode(_, nil, _), do: {:ok, nil}

  defp decode(page_id, token, version) when is_binary(token) and byte_size(token) <= 4096 do
    case Phoenix.Token.decrypt(Endpoint, salt(version), token, max_age: @lifetime) do
      {:ok, %{page_id: ^page_id} = receipt} -> {:ok, receipt}
      _ -> {:error, :invalid_receipt}
    end
  end

  defp decode(_, _, _), do: {:error, :invalid_receipt}

  defp decode(page_id, token) do
    decode(page_id, token, Reconsiderations.results_version(page_id))
  end

  def restore(page_id, token) do
    with {:ok, %{} = receipt} <- decode(page_id, token),
         false <- spent?(receipt.nonce) do
      {:ok, receipt.choices}
    else
      true -> {:error, :spent}
      _ -> {:error, :invalid_receipt}
    end
  end

  def remove(page_id, token) do
    Repo.transaction(fn -> take!(page_id, token) && :removed end, log: false)
    |> Updates.results_changed(page_id)
  end

  # Called inside the same transaction as the account write or removal.
  def take!(page_id, token) do
    case decode(page_id, token) do
      {:ok, %{} = receipt} ->
        spend(receipt)
        apply_delta(page_id, receipt.choices, nil)
        receipt.choices

      _ ->
        Repo.rollback(:invalid_receipt)
    end
  end

  defp spend(receipt) do
    unless mark_once("redeem", receipt.nonce, 32), do: Repo.rollback(:spent)
  end

  defp spent?(nonce) do
    digest = :crypto.hash(:sha256, ["redeem", nonce])

    Repo.exists?(from(u in "reconsideration_receipt_uses", where: u.digest == ^digest),
      log: false
    )
  end

  defp mark_once(scope, nonce, days) do
    row = %{
      digest: :crypto.hash(:sha256, [scope, nonce]),
      purge_on: Date.add(Date.utc_today(), days)
    }

    {n, _} =
      Repo.insert_all("reconsideration_receipt_uses", [row], on_conflict: :nothing, log: false)

    n == 1
  end

  def prune do
    Repo.delete_all(
      from u in "reconsideration_receipt_uses", where: u.purge_on <= ^Date.utc_today()
    )
  end

  defp apply_delta(id, previous, current) do
    Repo.insert_all("reconsideration_guest_totals", [%{reconsideration_id: id}],
      on_conflict: :nothing,
      log: false
    )

    query = from g in "reconsideration_guest_totals", where: g.reconsideration_id == ^id
    counters = Repo.one!(from(g in query, select: g.counters, lock: "FOR UPDATE"), log: false)
    updated = counters |> adjust(previous, -1) |> adjust(current, 1)
    Repo.update_all(query, [set: [counters: updated]], log: false)
  end

  defp adjust(counters, nil, _), do: counters

  defp adjust(counters, answers, amount) do
    changed = Enum.any?(answers, fn {_, a} -> a["before"] != a["after"] end)
    cells = Enum.map(answers, fn {id, a} -> "#{id}:#{a["before"]}:#{a["after"]}" end)
    keys = if changed, do: ["total", "changed" | cells], else: ["total" | cells]

    Enum.reduce(keys, counters, fn key, acc ->
      case Map.get(acc, key, 0) + amount do
        0 -> Map.delete(acc, key)
        n when n > 0 -> Map.put(acc, key, n)
        _ -> Repo.rollback(:invalid_receipt)
      end
    end)
  end
end
