defmodule Datumo.Erasure.RequestErasure.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Erasure.Events.{ErasureDeferred, ErasureRequested}
  alias Datumo.Erasure.{RequestErasure, Rules}

  @pack ~w(datumo.erasure.ErasureRequested datumo.erasure.ErasureDeferred
           datumo.erasure.ErasureCompleted datumo.erasure.ErasureRefused)

  # The pack's events of the person, and the app's events holding their data
  # for a purpose that keeps it (the subject a tag of the event).
  @impl true
  def query(%RequestErasure{subject_id: id, rules: rules}) do
    holders =
      for rule <- rules || [],
          rule["retain"],
          %{"type" => type, "tag" => tag} <- rule["holders"],
          tag != nil,
          uniq: true,
          do: types([type]) |> tags(["#{tag}:#{id}"])

    join([types(@pack) |> tags(["datumo.erasure.subject:#{id}"]) | holders])
  end

  @impl true
  def initial_state, do: %{open: MapSet.new(), held: []}

  @impl true
  def apply_event(state, %{"event_type" => type, "event_data" => %{"purpose" => p}})
      when type in ~w(datumo.erasure.ErasureRequested datumo.erasure.ErasureDeferred),
      do: %{state | open: MapSet.put(state.open, p)}

  def apply_event(state, %{"event_type" => type, "event_data" => %{"purpose" => p}})
      when type in ~w(datumo.erasure.ErasureCompleted datumo.erasure.ErasureRefused),
      do: %{state | open: MapSet.delete(state.open, p)}

  def apply_event(state, record), do: %{state | held: [record | state.held]}

  @impl true
  def execute(%RequestErasure{} = cmd, state) do
    rules = cmd.rules || []
    known = Enum.map(rules, & &1["purpose"])
    asked = if cmd.purposes in [nil, []], do: known, else: cmd.purposes

    cond do
      asked == [] ->
        {:error, :no_personal_data}

      Enum.any?(asked, &(&1 not in known)) ->
        {:error, :unknown_purpose}

      true ->
        events =
          for rule <- rules,
              rule["purpose"] in asked,
              not MapSet.member?(state.open, rule["purpose"]),
              do: decide(rule, cmd, state.held)

        if events == [], do: {:error, :already_requested}, else: {:ok, events}
    end
  end

  defp decide(%{"retain" => period} = rule, cmd, held) when period != nil do
    until = until(rule, cmd.received_on, held)

    if Date.compare(until, cmd.received_on) == :gt,
      do: %ErasureDeferred{
        subject_id: cmd.subject_id,
        purpose: rule["purpose"],
        received_on: cmd.received_on,
        until: until,
        ground: rule["ground"] || "kept #{Enum.join(period, " ")}"
      },
      else: requested(rule, cmd)
  end

  defp decide(rule, cmd, _held), do: requested(rule, cmd)

  defp requested(rule, cmd),
    do: %ErasureRequested{
      subject_id: cmd.subject_id,
      purpose: rule["purpose"],
      received_on: cmd.received_on,
      due_on: Rules.plus(cmd.received_on, [1, "months"])
    }

  # The period runs from the `from:` date of the latest event holding the
  # data, or from when it was written. When an event doesn't say (or the
  # subject isn't a tag, so they can't be read), from the request: never
  # sooner than the law asks.
  defp until(rule, received_on, held) do
    types = for h <- rule["holders"], do: h["type"]
    untagged = Enum.any?(rule["holders"], &is_nil(&1["tag"]))
    records = Enum.filter(held, &(&1["event_type"] in types))

    dates =
      for r <- records do
        if rule["from"],
          do: Rules.date(r["event_data"][rule["from"]]),
          else: Rules.date((r["event_metadata"] || %{})["recorded_at"])
      end

    start =
      if untagged or nil in dates or dates == [],
        do: if(records == [] and not untagged, do: nil, else: received_on),
        else: Enum.max(dates, Date)

    if start, do: Rules.plus(start, rule["retain"]), else: received_on
  end
end
