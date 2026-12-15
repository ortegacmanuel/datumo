defmodule Datumo.Model.Vocabulary do
  @moduledoc """
  The model's vocabulary, as `vocabulary do … end` declares it (since
  0.7.59): `labels` (`[{field, text}]`), enum fields' `values` (`[{field,
  [{value, text}]}]`) and `messages` (`[{reason, text}]`), in the order
  written. `Datumo.Vocabulary` reads it, with each slice's own words over it.
  """

  defstruct labels: [], values: [], messages: []

  @type words :: [{atom(), String.t()}]
  @type t :: %__MODULE__{
          labels: words(),
          values: [{atom(), words()}],
          messages: words()
        }

  @doc false
  # The `vocabulary` block's entries as a vocabulary, and its problems.
  def build(entries) do
    {vocabulary, problems} =
      Enum.reduce(entries, {%__MODULE__{}, []}, fn
        {:label, field, text, opts}, {v, ps} ->
          say = &"vocabulary: label #{inspect(field)} #{&1}"

          cond do
            not is_atom(field) or field == nil ->
              {v, ps ++ ["vocabulary: a label names a field (an atom), not #{inspect(field)}"]}

            not is_binary(text) ->
              {v, ps ++ [say.("is words (a string), not #{inspect(text)}")]}

            Keyword.has_key?(v.labels, field) ->
              {v, ps ++ [say.("is said twice")]}

            not Keyword.keyword?(opts) or Keyword.keys(opts) -- [:values] != [] ->
              {v, ps ++ [say.("takes only `values:`, not #{inspect(opts)}")]}

            Keyword.has_key?(opts, :values) and not words?(opts[:values]) ->
              {v,
               ps ++
                 [
                   say.(
                     "`values:` is a keyword list of value: \"words\", not #{inspect(opts[:values])}"
                   )
                 ]}

            true ->
              v = %{v | labels: v.labels ++ [{field, text}]}

              v =
                if opts[:values] in [nil, []],
                  do: v,
                  else: %{v | values: v.values ++ [{field, opts[:values]}]}

              {v, ps ++ duplicates(opts[:values] || [], say, "`values:`")}
          end

        {:message, reason, text}, {v, ps} ->
          say = &"vocabulary: message #{inspect(reason)} #{&1}"

          cond do
            not is_atom(reason) or reason == nil ->
              {v,
               ps ++ ["vocabulary: a message is for a reason (an atom), not #{inspect(reason)}"]}

            not is_binary(text) ->
              {v, ps ++ [say.("is words (a string), not #{inspect(text)}")]}

            Keyword.has_key?(v.messages, reason) ->
              {v, ps ++ [say.("is said twice")]}

            true ->
              {%{v | messages: v.messages ++ [{reason, text}]}, ps}
          end
      end)

    {vocabulary, problems}
  end

  @doc false
  # Whether `term` is a keyword list of words: `[atom: "text"]`.
  def words?(term),
    do: is_list(term) and Enum.all?(term, &match?({k, t} when is_atom(k) and is_binary(t), &1))

  @doc false
  # A command's or a read model's own `labels:` and `values:`: `{%{labels:,
  # values:}, problems}`. The fields they name are the declared ones, or the
  # command struct's; an enum field's values are its `Ecto.Enum`'s.
  def element_words(module, opts, fields, kind, resolved?) do
    say = &"#{inspect(module)}: #{&1}"
    known = known_fields(module, fields, kind, resolved?)
    schema? = resolved? and Datumo.Exported.exported?(module, :__schema__, 1)

    {labels, label_problems} =
      case Keyword.fetch(opts, :labels) do
        :error ->
          {nil, []}

        {:ok, labels} ->
          if words?(labels),
            do:
              {labels,
               unknown(Keyword.keys(labels), known, say, "`labels:`") ++
                 duplicates(labels, say, "`labels:`")},
            else:
              {nil,
               [say.("`labels:` is a keyword list of field: \"words\", not #{inspect(labels)}")]}
      end

    {values, value_problems} =
      case Keyword.fetch(opts, :values) do
        :error ->
          {nil, []}

        {:ok, values} ->
          if is_list(values) and Enum.all?(values, &match?({f, _} when is_atom(f), &1)) and
               Enum.all?(values, fn {_, w} -> words?(w) end) do
            {values,
             unknown(Keyword.keys(values), known, say, "`values:`") ++
               duplicates(values, say, "`values:`") ++
               if(schema?, do: enum_problems(module, values, say), else: [])}
          else
            {nil,
             [
               say.(
                 "`values:` is a keyword list of field: [value: \"words\"], not #{inspect(values)}"
               )
             ]}
          end
      end

    {%{labels: labels, values: values}, label_problems ++ value_problems}
  end

  defp known_fields(_module, fields, _kind, _resolved?) when is_list(fields),
    do: Keyword.keys(fields)

  defp known_fields(module, nil, :struct, true) do
    if Datumo.Exported.exported?(module, :__schema__, 1),
      do: module.__schema__(:fields),
      else: module.__struct__() |> Map.from_struct() |> Map.keys()
  end

  defp known_fields(_module, _fields, _kind, _resolved?), do: nil

  defp unknown(_names, nil, _say, _what), do: []

  defp unknown(names, known, say, what) do
    for name <- names, name not in known, do: say.("#{what} names #{inspect(name)}, not a field")
  end

  defp duplicates(words, say, what) do
    keys = Keyword.keys(words)
    for k <- Enum.uniq(keys -- Enum.uniq(keys)), do: say.("#{what} says #{inspect(k)} twice")
  end

  defp enum_problems(module, values, say) do
    for {field, words} <- values,
        field in module.__schema__(:fields),
        problem <- enum_problem(module, field, words),
        do: say.("`values:` #{inspect(field)} #{problem}")
  end

  defp enum_problem(module, field, words) do
    case Datumo.Vocabulary.enum_values(module, field) do
      nil ->
        ["isn't an enum field (Ecto.Enum)"]

      allowed ->
        for {value, _} <- words, value not in allowed, do: "has no value #{inspect(value)}"
    end
  end
end
