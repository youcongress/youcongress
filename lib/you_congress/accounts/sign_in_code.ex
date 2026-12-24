defmodule YouCongress.Accounts.SignInCode do
  @moduledoc """
  A short-lived email challenge held only by the requesting LiveView.
  Replace it on resend and discard it after verification or disconnection.
  """

  alias YouCongress.Accounts.{User, UserNotifier, UserToken}
  alias YouCongress.RateLimiter

  def deliver(email) do
    with :ok <- RateLimiter.check(:email_delivery_global, :global, 10_000, 86_400),
         {code, record} = UserToken.build_confirmation_code(%User{email: email}),
         {:ok, _} <- UserNotifier.deliver_sign_in_code(email, code) do
      {:ok,
       %{
         email: email,
         hash: record.token,
         remaining: 5,
         expires: System.monotonic_time(:second) + 600
       }}
    end
  end

  def verify(challenge, code) when is_binary(code) do
    cond do
      System.monotonic_time(:second) >= challenge.expires ->
        :expired

      Plug.Crypto.secure_compare(challenge.hash, UserToken.hash_token(String.trim(code))) ->
        {:ok, challenge.email}

      challenge.remaining <= 1 ->
        :exhausted

      true ->
        {:incorrect, %{challenge | remaining: challenge.remaining - 1}}
    end
  end
end
