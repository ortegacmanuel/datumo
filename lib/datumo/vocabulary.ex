defmodule Datumo.Vocabulary do
  @moduledoc """
  The words a person reads for the model (since 0.7.59): a refusal's
  message (a scenario's `says:`), and a field's label and an enum value's
  where a model still says them (the old `vocabulary`, a command's or a read
  model's `labels:` and `values:`, a slice's `refusals`; see «A refusal's
  words» in `Datumo.Model`). Otherwise a field's words are its name made
  readable; a page says its own (`datumo_live`'s `labels:`, `values:`).

      Datumo.Vocabulary.label(Library.Model, "Lend book", :due_on)
      #=> "Return by"
      Datumo.Vocabulary.message(Library.Model, "Lend book", :book_already_lent)
      #=> "This copy is out; reserve it instead."

  `model` is the model module or its `%Datumo.Model{}`; `slice` a slice's
  name (a pack's as `namespace/name`), a `%Datumo.Model.Slice{}`, or `nil`
  for the model's words alone. A field's words are found in this order:

    1. the slice's element: its command's (a state change, an automation) or
       its read model's (a state view) `labels:` / `values:`;
    2. the model's `vocabulary`;
    3. the field's name, made readable (`due_on` → `"Due on"`).

  A refusal's message: the slice's `refusals`, the vocabulary's `message`,
  the app's words for the entry point's errors (`config :datumo, words:`,
  since 0.7.109), Datumo's own for them (`defaults/0`), then the reason
  made readable.

  The entry point's errors are Datumo's, not a slice's: `:forbidden`,
  `:store_unavailable`, `:unknown_slice`, `:retired_slice`. An app says
  them in its language in its config, outside the model; every transport
  (pages, JSON API, MCP) reads them:

      config :datumo, words: [forbidden: "No tienes permiso para esto."]

  Only those four are read there: a refusal's words are its scenario's
  `says:`. For a pack's slice the app's vocabulary comes first: the
  pack's words are its defaults, in its own language, and the app's model
  says them in the app's.

  Nothing here raises for a word that isn't said: a screen always has
  something to show. The `:refusal_messages` rule (`Datumo.Rules`, in the
  app's rules test) is what holds that each refusal has its words.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @defaults [
    store_unavailable: "We can't reach the data right now. Try again in a moment.",
    forbidden: "You aren't allowed to do this.",
    unknown_slice: "There's no such action.",
    retired_slice: "This action isn't available any more."
  ]

  @doc "Datumo's words for the entry point's own errors, in English."
  def defaults, do: @defaults

  @doc """
  The app's words for the entry point's own errors (`config :datumo,
  words:`, since 0.7.109), over `defaults/0`: only `defaults/0`'s reasons.
  """
  def configured do
    words = Application.get_env(:datumo, :words, [])

    for {reason, _} <- @defaults,
        text = Keyword.get(words, reason),
        is_binary(text),
        do: {reason, text}
  end

  @doc "A field's label. See the moduledoc for the order."
  def label(model, slice, field) do
    {model, slice} = resolve(model, slice)
    field = atom(field)

    first([element_word(slice, :labels, field), kw(model.vocabulary.labels, field)], slice) ||
      humanize(field)
  end

  @doc "An enum value's label: `value(Model, \"Lend book\", :format, :ebook)`."
  def value(model, slice, field, value) do
    {model, slice} = resolve(model, slice)
    field = atom(field)
    value = atom(value)

    first(
      [
        slice |> element_values(field) |> word(value),
        model.vocabulary.values |> kw(field) |> word(value)
      ],
      slice
    ) || humanize(value)
  end

  @doc """
  An enum field's values and their labels, `[{value, text}]`, in the
  `Ecto.Enum`'s order: what a select shows. `[]` when the slice's command or
  read model has no such enum field.
  """
  def values(model, slice, field) do
    {resolved_model, resolved_slice} = resolve(model, slice)
    field = atom(field)

    case element(resolved_slice) do
      %{module: module} when is_atom(module) and module != nil ->
        for v <- enum_values(module, field) || [],
            do: {v, value(resolved_model, resolved_slice, field, v)}

      _ ->
        []
    end
  end

  @doc "A reason's message. See the moduledoc for the order."
  def message(model, slice, reason) do
    {model, slice} = resolve(model, slice)
    reason = atom(reason)

    own = slice && kw(slice.refusals, reason)
    app = kw(model.vocabulary.messages, reason)

    first([own, app], slice) || kw(configured(), reason) || kw(@defaults, reason) ||
      humanize(reason)
  end

  @doc """
  Whether the model says words for `reason` for this slice, its own or the
  vocabulary's (not Datumo's defaults, not a readable name).
  """
  def message?(model, slice, reason) do
    {model, slice} = resolve(model, slice)
    reason = atom(reason)

    kw(model.vocabulary.messages, reason) != nil or
      (slice != nil and kw(slice.refusals, reason) != nil)
  end

  @doc """
  A changeset's errors in the model's words, by field: `%{field =>
  [message]}`. Each error's validation (`:required`, `:cast`, `:length`,
  `:number`, `:inclusion`, …) is a reason like any other: the vocabulary's
  `message :required, "…"` says it (with `%{count}`-style bindings filled
  in), else Ecto's own words do.
  """
  def errors(model, slice, %Ecto.Changeset{} = changeset) do
    {model, slice} = resolve(model, slice)

    Ecto.Changeset.traverse_errors(changeset, fn {text, opts} ->
      own = slice && kw(slice.refusals, opts[:validation])
      app = kw(model.vocabulary.messages, opts[:validation])

      (first([own, app], slice) || text)
      |> fill(opts)
    end)
  end

  defp fill(text, opts) do
    Enum.reduce(opts, text, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> to_string(bound(value)) end)
    end)
  end

  defp bound(value) when is_list(value), do: Enum.join(value, ", ")
  defp bound({_, _} = value), do: inspect(value)
  defp bound(value), do: value

  @doc "A name made readable: `:due_on` → `\"Due on\"`."
  def humanize(name) do
    name
    |> to_string()
    |> String.replace("_", " ")
    |> String.trim()
    |> String.capitalize()
  end

  @doc false
  # An Ecto schema's enum field's values, in order; nil for any other field.
  def enum_values(module, field) do
    if is_atom(field) and Datumo.Exported.exported?(module, :__schema__, 1) and
         field in module.__schema__(:fields) do
      case module.__schema__(:type, field) do
        {:parameterized, {Ecto.Enum, _}} -> Ecto.Enum.values(module, field)
        {:parameterized, Ecto.Enum, _} -> Ecto.Enum.values(module, field)
        {:array, {:parameterized, {Ecto.Enum, _}}} -> Ecto.Enum.values(module, field)
        {:array, {:parameterized, Ecto.Enum, _}} -> Ecto.Enum.values(module, field)
        _ -> nil
      end
    end
  end

  # The slice's own word first, but a pack's slice takes the app's first.
  defp first([own, app], %Slice{pack: pack}) when pack != nil, do: app || own
  defp first([own, app], _slice), do: own || app

  defp element(nil), do: nil
  defp element(%Slice{type: :state_view, read_model: e}), do: e
  defp element(%Slice{command: e}), do: e

  defp element_word(slice, key, field) do
    case element(slice) do
      %{^key => words} when is_list(words) -> kw(words, field)
      _ -> nil
    end
  end

  defp element_values(slice, field) do
    case element(slice) do
      %{values: values} when is_list(values) -> kw(values, field)
      _ -> nil
    end
  end

  defp word(nil, _value), do: nil
  defp word(words, value), do: kw(words, value)

  defp resolve(model, slice) do
    model = model(model)
    {model, find(model, slice)}
  end

  defp model(%Model{} = model), do: model

  defp model(module) when is_atom(module) do
    Code.ensure_loaded!(module)
    module.__datumo_model__()
  end

  defp find(_model, nil), do: nil
  defp find(_model, %Slice{} = slice), do: slice

  defp find(model, name) when is_binary(name) do
    case Enum.find(Model.all_slices(model), fn {_, s} -> s.name == name end) do
      {_, slice} -> slice
      nil -> raise ArgumentError, "the model has no slice #{inspect(name)}"
    end
  end

  defp atom(name) when is_atom(name), do: name
  # A name a caller sent as a string, as the atom the model knows; a name no
  # model knows stays a string, and is only made readable.
  defp atom(name) when is_binary(name) do
    String.to_existing_atom(name)
  rescue
    ArgumentError -> name
  end

  defp kw(nil, _key), do: nil
  defp kw(words, key) when is_atom(key), do: Keyword.get(words, key)
  defp kw(_words, _key), do: nil
end
