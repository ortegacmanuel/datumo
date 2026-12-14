defmodule Datumo.Auth.Link do
  @moduledoc """
  The tokens in the links the account mails carry (an invitation, a password
  reset): `HMAC-SHA256(<APP>_TOKEN_SECRET, request id)`, URL-safe Base64.
  Recomputed on each try to send, so a retry sends the same link; the events
  keep only its fingerprint (`Datumo.Auth.Token.fingerprint/1`).

  The secret is the server's `<APP>_TOKEN_SECRET` (`mix datumo.deploy.setup`
  generates it: the pack's `env:`). Without it, in development and tests
  (Mix running, not `:prod`), a secret derived from the app's name is used,
  with a warning; anywhere else it raises: a link can't be made.
  Rotating the secret voids the open links, nothing else.
  """

  require Logger

  @doc "The link token of a request (an invitation's or a reset's id)."
  def token(request_id) when is_binary(request_id) do
    :hmac
    |> :crypto.mac(:sha256, secret(), request_id)
    |> Base.url_encode64(padding: false)
  end

  @doc "The fingerprint of a request's token: what its event keeps and is found by."
  def fingerprint(request_id), do: request_id |> token() |> Datumo.Auth.Token.fingerprint()

  @doc "The variable that holds the secret: `<APP>_TOKEN_SECRET`."
  def variable(app \\ app()), do: String.upcase(to_string(app)) <> "_TOKEN_SECRET"

  @doc false
  def secret do
    app = app()

    case System.get_env(variable(app)) do
      value when is_binary(value) and byte_size(value) >= 32 ->
        value

      _ ->
        if development?() do
          warn_once(app)
          :crypto.hash(:sha256, "datumo.auth development token secret: #{app}")
        else
          raise "#{variable(app)} isn't set (32 characters or more): no link can be made; " <>
                  "mix datumo.deploy.setup generates it in the server's .env"
        end
    end
  end

  @doc """
  What's wrong with the secret here: `[]`, or the problem. For a release's
  preflight or a check on the server.
  """
  def problems do
    case System.get_env(variable()) do
      value when is_binary(value) and byte_size(value) >= 32 -> []
      _ -> ["#{variable()} isn't set (32 characters or more): invitation and reset links fail"]
    end
  end

  defp development? do
    Code.ensure_loaded?(Mix) and function_exported?(Mix, :env, 0) and Mix.env() != :prod
  end

  defp warn_once(app) do
    key = {__MODULE__, :warned}

    unless :persistent_term.get(key, false) do
      :persistent_term.put(key, true)
      Logger.warning("#{variable(app)} isn't set: links use a development secret")
    end
  end

  defp app do
    model =
      try do
        Datumo.Pack.app_model(Datumo.Auth)
      rescue
        _ -> nil
      end

    (model && Application.get_application(model)) || :datumo_auth
  end
end
