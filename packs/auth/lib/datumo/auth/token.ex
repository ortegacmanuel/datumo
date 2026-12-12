defmodule Datumo.Auth.Token do
  @moduledoc """
  Tokens for sessions and API keys. A token is 256 random bits; what the
  events keep, and what every lookup is by, is its **fingerprint**:
  `sha256(token)` in lowercase hex. No salt, on purpose: the token can't be
  guessed, and the same token must give the same tag.
  """

  @doc "A new token: 32 random bytes, URL-safe Base64."
  def new, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc """
  The fingerprint of a token, or `nil` when it isn't one (shorter than 32
  bytes): a command without it is refused by its shape.
  """
  def fingerprint(token) when is_binary(token) and byte_size(token) >= 32,
    do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)

  def fingerprint(_token), do: nil
end
