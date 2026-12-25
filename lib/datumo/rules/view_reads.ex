defmodule Datumo.Rules.ViewReads do
  @moduledoc """
  What a view's steps say it reads is what its code reads (since 0.7.94).
  The view's `reads` is the union of its steps' (`Datumo.Model`); the
  runtime wakes its processors and watchers on it. While the story is
  told (`Datumo.Model.Story.observed/1`), its read model's queries select
  some event types; they must be the same:

    * the code selects a type no step of the view reads: the view changes
      when it's appended and nothing wakes on it;
    * a step reads a type the code never selects: the arrow is drawn, the
      view never reads it.

  Only the views with told steps are checked, and only what the story
  makes the code read: a follow-up type reached in a state the story never
  shows isn't seen. A query that selects any type passes the first check.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:view_reads]` (`Datumo.Rules`). Pending entries: view titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model
  alias Datumo.Model.{Slice, Story}

  @impl true
  def name, do: :view_reads

  @impl true
  def description, do: "a view's steps read what its code reads, both ways"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    observed = Story.observed(model)

    for {_, %Slice{type: :state_view, name: name, reads: reads}} <- Model.slices(model),
        selected = Map.get(observed, name),
        selected != nil,
        finding <- findings(name, MapSet.new(reads), selected),
        do: {name, finding}
  end

  defp findings(name, reads, selected) do
    unread =
      if selected == :all,
        do: [],
        else:
          for(
            type <- Enum.sort(MapSet.difference(selected, reads)),
            do:
              "#{name}: its query selects #{type}, which no step of it reads: add it to " <>
                "the `reads` of the first step that shows it"
          )

    never =
      if selected == :all,
        do: [],
        else:
          for(
            type <- Enum.sort(MapSet.difference(reads, selected)),
            do:
              "#{name}: a step reads #{type}, which its query never selected while the " <>
                "story was told: drop the read, or have the query select it"
          )

    unread ++ never
  end
end
