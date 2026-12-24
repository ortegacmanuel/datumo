defmodule Datumo.Rules.ExampleEmails do
  @moduledoc """
  A scenario's e-mail addresses can't reach anyone (since 0.7.91). Every
  e-mail-shaped string a scenario writes, anywhere in it, uses a domain kept
  for examples (RFC 2606, RFC 6761): `example.com`, `example.org`,
  `example.net` (or a name under them), or a name ending in `.test`,
  `.example` or `.invalid`. `ana@example.com`, `ana@lastrojas.test`.

  A real-looking address in a story ends up on a screen, in a test e-mail or
  in a board, and a real person may own it. The message names the domain,
  never the address.

  A pack's slices aren't checked: their scenarios are the pack's.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:example_emails]` (`Datumo.Rules`). Pending entries: slice
  titles. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model
  alias Datumo.Model.Slice

  @impl true
  def name, do: :example_emails

  @impl true
  def description, do: "a scenario's e-mail addresses use a domain kept for examples"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()

    lines =
      for step <- Datumo.Model.Story.steps(model),
          domains =
            for(
              %Datumo.Model.Element{story: %{values: values}} <- [step.command | step.events],
              text <- strings(values),
              Datumo.Model.Scenarios.email?(text),
              domain = domain(text),
              not reserved?(domain),
              uniq: true,
              do: domain
            ),
          domains != [],
          do:
            {step.title,
             "#{step.title}: its lines write addresses at " <>
               Enum.map_join(domains, ", ", &"@#{&1}") <>
               ", which someone may own: use a domain kept for examples (@example.com, @<name>.test)"}

    lines ++
      for {_, %Slice{scenarios_module: scenarios, pack: nil} = slice} <- Model.slices(model),
          scenarios != nil,
          Code.ensure_loaded?(scenarios),
          function_exported?(scenarios, :__datumo_scenarios__, 0),
          %{name: name} = meta <- scenarios.__datumo_scenarios__().scenarios,
          domains =
            meta |> Map.get(:emails, []) |> Enum.map(&domain/1) |> Enum.reject(&reserved?/1),
          domains != [],
          do:
            {slice.name,
             "#{slice.name}: scenario #{inspect(name)} writes addresses at " <>
               Enum.map_join(Enum.uniq(domains), ", ", &"@#{&1}") <>
               ", which someone may own: use a domain kept for examples (@example.com, @<name>.test)"}
  end

  defp strings(text) when is_binary(text), do: [text]
  defp strings(list) when is_list(list), do: Enum.flat_map(list, &strings/1)
  defp strings({_, value}), do: strings(value)
  defp strings(%_{}), do: []
  defp strings(map) when is_map(map), do: map |> Map.values() |> strings()
  defp strings(_), do: []

  defp domain(email), do: email |> String.split("@") |> List.last() |> String.downcase()

  @doc false
  def reserved?(domain) do
    domain in ~w(example.com example.org example.net) or
      Enum.any?(
        ~w(.example.com .example.org .example.net .test .example .invalid),
        &String.ends_with?(domain, &1)
      )
  end
end
