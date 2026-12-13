defmodule Datumo.Erasure.Rules do
  @moduledoc """
  What the app's model says about a person's data, as command data: for
  each purpose holding values of the pack's subject, its rule and the
  app's events that hold them. `RequestErasure` carries it (filled by the
  server), so the decision reads only its command and events, and the
  pack's scenarios mean the same in every app.

  A rule: `%{"purpose" => "account", "erase" => "on_request"}`, or
  `%{"purpose" => "eudr", "retain" => [5, "years"], "from" => "signed_on",
  "ground" => "…", "holders" => [%{"type" => "ContractSigned", "tag" =>
  "user"}]}` (`"tag"` `nil` when the subject isn't one of the event's tags).
  """

  alias Datumo.Model

  @doc "The rules of `model` (data) for the subject field `subject`."
  def of(%Model{} = model, subject) do
    modules = event_modules(model)
    personal = Model.personal(model)

    holders =
      for {type, fields} <- personal,
          {_field, %{subject: ^subject, purpose: purpose}} <- fields,
          uniq: true,
          do: {purpose, %{"type" => type, "tag" => tag(modules[type], subject)}}

    for %Model.Purpose{} = p <- model.purposes,
        Enum.any?(holders, &(elem(&1, 0) == p.name)) do
      %{"purpose" => to_string(p.name)}
      |> put("erase", p.erase && to_string(p.erase))
      |> put("retain", p.retain && [elem(p.retain, 0), to_string(elem(p.retain, 1))])
      |> put("from", p.from && to_string(p.from))
      |> put("ground", p.ground)
      |> Map.put("holders", for({name, h} <- holders, name == p.name, do: h))
    end
  end

  @doc "The rules of the app that brought the pack in."
  def current do
    subject = Datumo.Pack.settings(Datumo.Erasure).subject
    of(Datumo.Pack.model(Datumo.Erasure), subject)
  end

  defp put(map, _key, nil), do: map
  defp put(map, key, value), do: Map.put(map, key, value)

  defp event_modules(model) do
    for {_, s} <- Model.slices(model),
        %Model.Element{module: m, name: name} <- s.produces,
        is_atom(m) and m != nil,
        into: %{},
        do: {name, m}
  end

  # The tag whose path is the subject field, by its name.
  defp tag(nil, _subject), do: nil

  defp tag(module, subject) do
    Enum.find_value(Module.concat(Datumo.Event, module).spec().paths, fn
      {name, [^subject]} -> name
      _ -> nil
    end)
  end

  @doc """
  Until when a `retain:` rule keeps the person's data, asked on
  `received_on`, given the app's events holding it (`held`): the period runs
  from the `from:` date of the latest one, or from when it was written; when
  an event doesn't say (or the subject isn't a tag, so they can't be read),
  from `received_on`: never sooner than the law asks. `received_on` itself
  when nothing is held.
  """
  def until(rule, received_on, held) do
    types = for h <- rule["holders"], do: h["type"]
    untagged = Enum.any?(rule["holders"], &is_nil(&1["tag"]))
    records = Enum.filter(held, &(&1["event_type"] in types))

    dates =
      for r <- records do
        if rule["from"],
          do: date(r["event_data"][rule["from"]]),
          else: date((r["event_metadata"] || %{})["recorded_at"])
      end

    start =
      if untagged or nil in dates or dates == [],
        do: if(records == [] and not untagged, do: nil, else: received_on),
        else: Enum.max(dates, Date)

    if start, do: plus(start, rule["retain"]), else: received_on
  end

  @doc "`date` plus the period `[n, unit]`."
  def plus(date, [n, "days"]), do: Date.add(date, n)
  def plus(date, [n, "months"]), do: Date.shift(date, month: n)
  def plus(date, [n, "years"]), do: Date.shift(date, year: n)

  @doc "A date written in an event (`\"2026-12-12\"` or a datetime), or `nil`."
  def date(nil), do: nil
  def date(%Date{} = d), do: d

  def date(text) when is_binary(text) do
    case Date.from_iso8601(String.slice(text, 0, 10)) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  def date(_), do: nil
end
