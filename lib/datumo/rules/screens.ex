defmodule Datumo.Rules.Screens do
  @moduledoc """
  A screen holds together (see `Datumo.Model.screen/1`, since 0.7.84). The
  steps that name one screen are what one person sees on one page, so:

    * **one actor:** its slices' `access` agree. Steps for different actors
      on one screen are two screens drawn alike, or a lane the board puts
      in the wrong place;
    * **one subject:** the views on it that take arguments (`args:` on the
      read model) take the same ones, of the same types: the page gets them
      once, from its address. A view without `args` fits any screen.

  A **warning** for now (`severity/0`): it prints and fails nothing.
  Pending entries: screen names. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  @impl true
  def name, do: :screens

  @impl true
  def description, do: "the steps on one screen are for one actor and one subject"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    by_name = for {_, s} <- Datumo.Model.slices(model), into: %{}, do: {s.name, s}

    for screen <- Datumo.Model.screens(model), offence <- offences(screen, by_name), do: offence
  end

  defp offences(screen, by_name) do
    actors =
      if length(screen.access) > 1,
        do: [
          {screen.name,
           "screen #{inspect(screen.name)}: its steps are for different actors " <>
             "(#{Enum.map_join(screen.access, ", ", &inspect/1)}); one screen is one person's"}
        ],
        else: []

    args =
      for title <- screen.views,
          %{read_model: %{args: args}} = by_name[title],
          args not in [nil, []],
          do: {title, Enum.sort(args)}

    subjects =
      case args |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
        [_, _ | _] ->
          [
            {screen.name,
             "screen #{inspect(screen.name)}: its views take different arguments (" <>
               Enum.map_join(args, "; ", fn {t, a} -> "#{inspect(t)}: #{inspect(a)}" end) <>
               "); the page gets them once, so they must agree"}
          ]

        _ ->
          []
      end

    actors ++ subjects
  end
end
