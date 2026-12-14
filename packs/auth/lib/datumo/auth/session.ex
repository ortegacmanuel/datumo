defmodule Datumo.Auth.Session do
  @moduledoc """
  The rule of a session's life, one for the slices that need it: "Session"
  (the view the plug reads), "Renew session" and "End session". The app
  sets it on its `pack` line; the defaults are NAMU's (decided 04·11·2026):

    * `session_days: 30`: it ends 30 days after it started or was renewed;
    * `renew_after_days: 7`: renewable from then on, once per token;
    * `grace_seconds: 120`: a renewed token still works this long, for the
      requests that left with it.

  Pure: `now` and the rule come from the caller. Each slice folds a token's
  events (`fold/2`), and asks these functions about the folded state.
  """

  # `signed_in`: opened by signing in (with the password), not by a renewal:
  # what a sensitive command asks of a recent session (`fresh?/3`).
  @none %{account_id: nil, opened_at: nil, renewed_at: nil, ended: false, signed_in: false}

  @doc "The rule as the app set it (command data, so deciders stay pure)."
  def rule do
    s = Datumo.Pack.settings(Datumo.Auth)
    Map.take(s, [:session_days, :renew_after_days, :grace_seconds])
  end

  @doc "The event types a session's fold reads."
  def types,
    do: ~w(datumo.auth.SessionStarted datumo.auth.SessionRenewed datumo.auth.SessionEnded)

  @doc "What is known of each fingerprint, `%{fingerprint => session}`."
  def initial, do: %{}

  def fold(s, %{"event_type" => "datumo.auth.SessionStarted", "event_data" => d}),
    do:
      Map.put(s, d["fingerprint"], %{
        get(s, d["fingerprint"])
        | account_id: d["account_id"],
          opened_at: d["started_at"],
          signed_in: true
      })

  def fold(s, %{"event_type" => "datumo.auth.SessionRenewed", "event_data" => d}) do
    s
    |> Map.put(d["fingerprint"], %{
      get(s, d["fingerprint"])
      | account_id: d["account_id"],
        opened_at: d["renewed_at"]
    })
    |> Map.put(d["previous_fingerprint"], %{
      get(s, d["previous_fingerprint"])
      | renewed_at: d["renewed_at"]
    })
  end

  def fold(s, %{"event_type" => "datumo.auth.SessionEnded", "event_data" => d}),
    do: Map.put(s, d["fingerprint"], %{get(s, d["fingerprint"]) | ended: true})

  def fold(s, _record), do: s

  @doc "The session of a fingerprint (an empty one when unknown)."
  def get(s, fingerprint), do: Map.get(s, fingerprint, @none)

  @doc "Whether it works at `now`."
  def valid?(%{account_id: a, opened_at: o} = s, now, rule) when is_binary(a) and is_binary(o) do
    not s.ended and ms(o, now) < days(rule.session_days) and
      (is_nil(s.renewed_at) or ms(s.renewed_at, now) < rule.grace_seconds * 1000)
  end

  def valid?(_s, _now, _rule), do: false

  @doc "Whether it's due for renewal: valid, old enough, never renewed."
  def renewable?(s, now, rule),
    do:
      valid?(s, now, rule) and is_nil(s.renewed_at) and
        ms(s.opened_at, now) >= days(rule.renew_after_days)

  @doc """
  Whether it's valid and was opened by signing in (not renewed) less than
  `minutes` ago: enough for a sensitive command without the password again.
  """
  def fresh?(s, now, rule, minutes \\ 20),
    do: valid?(s, now, rule) and s.signed_in and ms(s.opened_at, now) < minutes * 60 * 1000

  @doc "What a caller asking about a fingerprint sees."
  def view(s, now, rule) do
    valid = valid?(s, now, rule)

    %{
      account_id: if(valid, do: s.account_id),
      valid: valid,
      opened_at: if(valid, do: s.opened_at),
      renewable: renewable?(s, now, rule),
      signed_in: valid and s.signed_in
    }
  end

  defp days(n), do: n * 24 * 3600 * 1000
  defp ms(from, to), do: DateTime.diff(at(to), at(from), :millisecond)
  defp at(%DateTime{} = t), do: t

  defp at(text) when is_binary(text) do
    {:ok, t, _} = DateTime.from_iso8601(text)
    t
  end
end
