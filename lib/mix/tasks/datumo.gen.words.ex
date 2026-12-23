defmodule Mix.Tasks.Datumo.Gen.Words do
  @shortdoc "Retired: the model's old vocabulary (use says: and page words)"
  @moduledoc """
  Retired since 0.7.89: the words a person reads aren't the model's any
  more (see «A refusal's words» in `Datumo.Model`). A refusal's words are
  its scenario's `says:`; a field's label and its values' words are each
  page's (`labels:`, `values:` on a `datumo_live` page); the screens' own
  are the app's `datumo_live` config. It still writes the old vocabulary,
  for a model that has one, and says so:

      mix datumo.gen.words label due_on "Due date"
      mix datumo.gen.words label format "Format" --value paperback=Paperback --value ebook=E-book
      mix datumo.gen.words message book_not_found "We don't have that book."
      mix datumo.gen.words refusal "Lend book" book_already_lent "Someone has it already."

  `label` and `message` go in the model's `vocabulary` block (added before
  the first chapter when there's none), replacing what it said for that
  field or reason. `refusal` is one slice's own words, in its `refusals`;
  the reason must be one its scenarios expect.
  """
  use Mix.Task

  @usage """
  mix datumo.gen.words label FIELD "Words" [--value VALUE=Words ...]
  mix datumo.gen.words message REASON "Words"
  mix datumo.gen.words refusal "Slice" REASON "Words"
  """

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [value: :keep])

    words =
      case argv do
        ["label", field, text] -> {:label, atom(field), text, values(opts)}
        ["message", reason, text] -> {:message, atom(reason), text}
        ["refusal", title, reason, text] -> {:refusal, title, atom(reason), text}
        _ -> Mix.raise(@usage)
      end

    if elem(words, 0) != :label and opts != [], do: Mix.raise("only `label` takes --value")

    Mix.shell().info([
      :yellow,
      "datumo.gen.words is retired: a refusal's words go in its scenario (`says:`), " <>
        "a field's on its page (`labels:`, `values:`). Writing the old vocabulary.",
      :reset
    ])

    ctx = Mix.DatumoGen.setup()
    Mix.DatumoGen.apply_change(Datumo.Gen.Change.put_words(ctx, words), said(words))
  end

  defp values(opts) do
    for {:value, pair} <- opts do
      case String.split(pair, "=", parts: 2) do
        [value, text] when value != "" -> {atom(value), text}
        _ -> Mix.raise("--value is VALUE=Words, not #{inspect(pair)}")
      end
    end
  end

  defp atom(name) do
    if Mix.DatumoGen.snake_name?(name, true),
      do: String.to_atom(name),
      else: Mix.raise("#{inspect(name)} isn't a field or reason name (snake_case)")
  end

  defp said({:label, field, _, _}), do: "The vocabulary says #{field}."
  defp said({:message, reason, _}), do: "The vocabulary says :#{reason}."
  defp said({:refusal, title, reason, _}), do: "#{title} says :#{reason} in its own words."
end
