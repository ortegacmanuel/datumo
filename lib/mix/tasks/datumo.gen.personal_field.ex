defmodule Mix.Tasks.Datumo.Gen.PersonalField do
  @shortdoc "Declares an event's field personal, in the model and its module"
  @moduledoc """
  Declares a field of an event personal (since 0.7.38): whose it is
  (`--subject`, a field that is an id) and why it's kept (`--purpose`). The
  model's entry gets `personal:` and the event's `@derive` lists the field,
  which keeps it out of `inspect/1`.

      mix datumo.gen.personal_field UserRegistered email --subject user_id --purpose account --unique
      mix datumo.gen.personal_field UserRegistered born_on --subject user_id --purpose account --forgotten nil

  The first argument is the event's type. Options:

    * `--unique`: no two subjects hold the same value (a `:string` only).
    * `--forgotten VALUE`: what the field reads as once erased. A string
      field defaults to `""`; any other type says it (`nil`, a number,
      `true`/`false`, or a string).
    * `--erase-on-request`, or `--retain 5:years [--from exported_on]`: the
      purpose's rule, when the model doesn't declare the purpose yet.

  When the event holds a person's value but not their id (who acted, by
  email), `--subject account_id.email` finds the subject by the value: whoever
  holds it as their unique `email` (since 0.7.46).

  A frozen event refuses: its records hold the value in the clear. With
  `--adopt` (since 0.7.46) it's declared anyway, retired ones too (a retired
  slice's event, or a `retired` line), for the one-time copy to move those
  values (`mix datumo.store.copy --adopt-personal`); a tag built from the
  field is dropped, as the copy drops it. When the model doesn't declare the
  event's fields yet, they're written from its struct (or the lock, for a
  type string), typed by the reference model or `--type field:type`.

      mix datumo.gen.personal_field PlanApproved approved_by --subject account_id.email --purpose account --adopt
      mix datumo.gen.personal_field PlotSurveyed surveyed_by --subject user_id --purpose account --adopt --type surveyed_on:date

  Otherwise a tagged field refuses: a tag can't hold personal data, and an
  event's tags don't change.
  """
  use Mix.Task

  @switches [
    subject: :string,
    purpose: :string,
    unique: :boolean,
    forgotten: :string,
    erase_on_request: :boolean,
    retain: :string,
    from: :string,
    adopt: :boolean,
    type: :keep
  ]

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: @switches)

    {type, field} =
      case argv do
        [type, field] -> {type, String.to_atom(field)}
        _ -> Mix.raise(usage())
      end

    subject = opts[:subject] || Mix.raise("--subject is required: " <> usage())
    purpose = opts[:purpose] || Mix.raise("--purpose is required: " <> usage())

    declared =
      [subject: subject(subject), purpose: String.to_atom(purpose)] ++
        if(Keyword.has_key?(opts, :forgotten), do: [forgotten: value(opts[:forgotten])], else: []) ++
        if opts[:unique], do: [unique: true], else: []

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.set_personal(ctx, type, field, declared, rule(opts),
        adopt: opts[:adopt] || false,
        types: types(Keyword.get_values(opts, :type))
      ),
      "#{type}: #{field} is personal (#{subject}'s, for #{purpose})." <>
        if(opts[:adopt],
          do: " Its old records: mix datumo.store.copy --adopt-personal (once, app stopped).",
          else: ""
        )
    )

    Mix.DatumoGen.ensure_personal(ctx)
  end

  defp subject(text) do
    case String.split(text, ".") do
      [field] -> String.to_atom(field)
      [subject, field] -> {String.to_atom(subject), String.to_atom(field)}
      _ -> Mix.raise("--subject is a field (user_id), or subject.field (account_id.email)")
    end
  end

  defp types(list) do
    Map.new(list, fn entry ->
      case String.split(entry, ":", parts: 2) do
        [field, type] when field != "" and type != "" -> {String.to_atom(field), type(type)}
        _ -> Mix.raise("--type is field:type (registered_on:date, or tags:array:string)")
      end
    end)
  end

  defp type("array:" <> type), do: {:array, type(type)}
  defp type(type), do: String.to_atom(type)

  defp rule(opts) do
    cond do
      opts[:erase_on_request] && opts[:retain] ->
        Mix.raise("--erase-on-request or --retain, not both")

      opts[:erase_on_request] ->
        [erase: :on_request]

      opts[:retain] ->
        retain =
          case String.split(opts[:retain], ":") do
            [n, unit] when unit in ~w(days months years) ->
              {String.to_integer(n), String.to_atom(unit)}

            _ ->
              Mix.raise("--retain is n:unit, unit one of days, months, years (5:years)")
          end

        [retain: retain] ++ if(opts[:from], do: [from: String.to_atom(opts[:from])], else: [])

      true ->
        nil
    end
  end

  # What the command line can say: nil, a boolean, a number, or a string.
  defp value("nil"), do: nil
  defp value("true"), do: true
  defp value("false"), do: false

  defp value(string) do
    case Integer.parse(string) do
      {n, ""} ->
        n

      _ ->
        case Float.parse(string) do
          {f, ""} -> f
          _ -> string
        end
    end
  end

  defp usage,
    do: "mix datumo.gen.personal_field UserRegistered email --subject user_id --purpose account"
end
