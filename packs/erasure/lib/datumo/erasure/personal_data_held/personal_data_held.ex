defmodule Datumo.Erasure.PersonalDataHeld do
  @moduledoc """
  What the app holds of a person, purpose by purpose, and what asking to be
  forgotten would do to each (args: `%{subject_id: id}`): what a screen
  shows before the person asks, and where each purpose stands after.

      %{subject_id: "u1",
        purposes: [
          %{purpose: "account", holds: true, on_request: :erase,
            until: nil, ground: nil, status: nil, due_on: nil},
          %{purpose: "contracts", holds: true, on_request: :keep,
            until: ~D[2031-06-30], ground: "Commercial code: 5 years",
            status: :deferred, due_on: nil}]}

  `holds`: `true` when an event of the app holds the person's data for the
  purpose, `false` when none does, `:unknown` when the app's events don't
  tag the person, so they can't be found. `on_request`: `:erase` within the
  month, or `:keep` until `until` on `ground` (the purpose's `retain:`,
  counted as "Request erasure" counts it). `status`: `nil`, `:requested`,
  `:deferred`, `:erased` or `:refused`, from the pack's events; `due_on`
  while requested.

  Whoever may ask for the person's erasure (the app's `may_request?/2`)
  may read it; anyone else reads `nil` (`visible?/2`).

  Today's date and the app's rules (`Datumo.Erasure.Rules`) are the server's
  (`generated/1`).
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Erasure.{Rules, SubjectEvents}

  @pack ~w(datumo.erasure.ErasureRequested datumo.erasure.ErasureDeferred
           datumo.erasure.ErasureExtended datumo.erasure.ErasureRefused
           datumo.erasure.ErasureCompleted)

  @impl true
  def args(params), do: %{subject_id: params["subject_id"]}

  @impl true
  def generated(_actor), do: %{today: Date.utc_today(), rules: Rules.current()}

  @impl true
  def query(%{subject_id: id, rules: rules}) do
    holders =
      for rule <- rules,
          %{"type" => type, "tag" => tag} <- rule["holders"],
          tag != nil,
          uniq: true,
          do: types([type]) |> tags(["#{tag}:#{id}"])

    join([types(@pack) |> tags(["datumo.erasure.subject:#{id}"]) | holders])
  end

  @impl true
  def initial_state, do: %{open: %{}, closed: %{}, held: []}

  @impl true
  def apply_event(state, %{"event_type" => "datumo.erasure." <> outcome} = record) do
    p = record["event_data"]["purpose"]

    closed =
      case outcome do
        "ErasureCompleted" -> Map.put(state.closed, p, :erased)
        "ErasureRefused" -> Map.put(state.closed, p, :refused)
        _ when p != nil -> Map.delete(state.closed, p)
        _ -> state.closed
      end

    %{state | open: SubjectEvents.apply(state.open, record), closed: closed}
  end

  def apply_event(state, record), do: %{state | held: [record | state.held]}

  @impl true
  def project(state, %{subject_id: id, rules: rules, today: today}) do
    purposes =
      for rule <- rules do
        types = for h <- rule["holders"], do: h["type"]
        untagged = Enum.all?(rule["holders"], &is_nil(&1["tag"]))
        found = Enum.any?(state.held, &(&1["event_type"] in types))
        until = if rule["retain"], do: Rules.until(rule, today, state.held)
        keep = until != nil and Date.compare(until, today) == :gt
        open = state.open[rule["purpose"]]

        %{
          purpose: rule["purpose"],
          holds: if(found, do: true, else: if(untagged, do: :unknown, else: false)),
          on_request: if(keep, do: :keep, else: :erase),
          until: if(keep, do: until),
          ground: if(keep, do: rule["ground"]),
          status: (open && open.kind) || state.closed[rule["purpose"]],
          due_on: open && open[:due_on]
        }
      end

    %{subject_id: id, purposes: purposes}
  end

  @impl true
  def visible?(%{subject_id: id}, actor),
    do:
      Datumo.Pack.hook(Datumo.Erasure, :may_request?, [
        Datumo.Pack.audit(Datumo.Erasure, actor),
        id
      ]) == true
end
