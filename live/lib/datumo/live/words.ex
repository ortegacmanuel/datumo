defmodule Datumo.Live.Words do
  @moduledoc """
  A page's own words for its fields (since 0.1.27): what a field is called
  and what each of its values says, written on the page, not in the model.

      use Datumo.Live.Page,
        model: Courses.Model,
        screen: "My courses",
        labels: [title: "Course"],
        values: [status: [enrolled: "Enrolled", waitlisted: "On the waitlist"]]

  A field the page doesn't name keeps the words Datumo gives it: the
  model's, if it still has an old `vocabulary`, else its humanized name. A
  value the page doesn't name shows as it is. The words reach every
  form, column and section on the page (`apply/2`); a component draws a
  column's values with `Datumo.Live.cell/3`.
  """

  @doc "The words a `use` line gives: `%{labels: [...], values: [...]}`."
  def from_options(opts) do
    labels = Keyword.get(opts, :labels, [])
    values = Keyword.get(opts, :values, [])

    unless Keyword.keyword?(labels) and Enum.all?(labels, fn {_, t} -> is_binary(t) end),
      do:
        raise(
          ArgumentError,
          "`labels:` is a keyword list of field: \"words\", not #{inspect(labels)}"
        )

    unless Keyword.keyword?(values) and
             Enum.all?(values, fn {_, vs} ->
               Keyword.keyword?(vs) and Enum.all?(vs, fn {_, t} -> is_binary(t) end)
             end),
           do:
             raise(
               ArgumentError,
               "`values:` is a keyword list of field: [value: \"words\"], not #{inspect(values)}"
             )

    %{labels: labels, values: values}
  end

  @doc """
  The words the model still says (an old `vocabulary`, `labels:`,
  `values:`) for the fields of the slices `titles`, that Datumo wouldn't
  derive: `%{labels: [...], values: [...]}`, what `mix
  datumo.live.gen.page` writes on a new page. A model without them gives
  none.
  """
  def said(model, titles) do
    alias Datumo.Vocabulary

    names =
      titles
      |> Enum.flat_map(fn title ->
        {_, slice} = Datumo.Live.slice!(model, title)

        fields =
          if slice.type == :state_view,
            do: Datumo.Live.view_fields(model, title),
            else: Datumo.Live.fields(model, title)

        for f <- fields, do: {title, f.name}
      end)
      |> Enum.uniq_by(fn {_, name} -> name end)

    vocabulary = model.__datumo_model__().vocabulary

    labels =
      for {title, name} <- names,
          (text = Vocabulary.label(model, title, name)) != Vocabulary.humanize(name),
          do: {name, text}

    values =
      for {title, name} <- names,
          said =
            (Vocabulary.values(model, title, name) ++
               for(
                 {v, _} <- Keyword.get(vocabulary.values, name, []),
                 do: {v, Vocabulary.value(model, title, name, v)}
               ))
            |> Enum.uniq_by(&elem(&1, 0))
            |> Enum.reject(fn {v, text} -> text == Vocabulary.humanize(v) end),
          said != [],
          do: {name, said}

    %{labels: labels, values: values}
  end

  @doc "`said/2`'s words as the options of a page's `use` line, or `\"\"`."
  def options(%{labels: [], values: []}), do: ""

  def options(%{labels: labels, values: values}) do
    [
      labels != [] && "labels: " <> inspect(labels),
      values != [] && "values: " <> inspect(values)
    ]
    |> Enum.filter(& &1)
    |> Enum.map_join(fn line -> ",\n    " <> line end)
  end

  @doc """
  `datumo` (a page's `@datumo`) with the page's words on its fields,
  columns, forms and sections.
  """
  def apply(datumo, nil), do: datumo
  def apply(datumo, %{labels: [], values: []}), do: datumo

  def apply(datumo, words) when is_map(datumo) do
    datumo
    |> update(:fields, &Enum.map(&1, fn f -> field(f, words) end))
    |> update(:view_fields, &Enum.map(&1, fn f -> column(f, words) end))
    |> update(:columns, &Enum.map(&1, fn c -> column(c, words) end))
    |> update(:forms, &Enum.map(&1, fn form -> __MODULE__.apply(form, words) end))
    |> update(:sections, &Enum.map(&1, fn s -> __MODULE__.apply(s, words) end))
    |> update(:open, &__MODULE__.apply(&1, words))
  end

  def apply(other, _words), do: other

  defp update(map, key, fun) do
    case Map.fetch(map, key) do
      {:ok, value} when is_list(value) or is_map(value) -> Map.put(map, key, fun.(value))
      _ -> map
    end
  end

  defp field(%{name: name} = f, words) do
    f = label(f, words)

    case word_for(words.values, name) do
      nil ->
        f

      values ->
        Map.merge(f, %{
          input: "select",
          options: for({v, text} <- values, do: {text, to_string(v)})
        })
    end
  end

  defp field(f, _words), do: f

  defp column(%{name: name} = c, words) do
    c = label(c, words)

    case word_for(words.values, name) do
      nil -> c
      values -> Map.put(c, :values, Map.new(values, fn {v, text} -> {to_string(v), text} end))
    end
  end

  defp column(c, _words), do: c

  defp label(%{name: name} = f, words) do
    case word_for(words.labels, name) do
      nil -> f
      text -> %{f | label: text}
    end
  end

  # A view read from the store names its columns with strings (its rows'
  # keys); the page's words name them with atoms.
  defp word_for(words, name) when is_atom(name), do: Keyword.get(words, name)

  defp word_for(words, name) when is_binary(name),
    do: Enum.find_value(words, fn {key, text} -> if Atom.to_string(key) == name, do: text end)

  defp word_for(_words, _name), do: nil
end
