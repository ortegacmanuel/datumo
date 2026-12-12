defmodule Datumo.Auth.Throttle do
  @moduledoc """
  Sign-in attempts, counted (`Datumo.RateLimit`, which `Datumo.App`
  starts): so many a minute per email (the pack's `sign_in_per_minute`,
  10), and per IP address when the app's sign-in screen asks (`ip/1`,
  `sign_in_per_ip_minute`, 60: an office shares one address). Over the limit, an attempt is refused before any password is
  compared; nothing locks an account, so nobody can lock anyone out.
  """

  @doc "`:ok`, or `{:error, retry_after_seconds}`."
  def email(email) when is_binary(email),
    do:
      hit(:sign_in_per_minute, {:datumo_auth_email, email |> String.trim() |> String.downcase()})

  def email(_email), do: :ok

  @doc "`:ok`, or `{:error, retry_after_seconds}`: for the app's sign-in screen, by `conn.remote_ip`."
  def ip(remote_ip), do: hit(:sign_in_per_ip_minute, {:datumo_auth_ip, remote_ip})

  defp hit(setting, key) do
    case Map.fetch!(Datumo.Pack.settings(Datumo.Auth), setting) do
      nil -> :ok
      n -> Datumo.RateLimit.hit(%{per_minute: nil, anonymous_per_minute: n}, {:ip, key})
    end
  end
end
