defmodule Datumo.Available do
  @moduledoc """
  What an actor can do now (since 0.7.79, experimental): every state change
  the actor may call, each tried without writing anything
  (`Datumo.Entry.try/6`) with only what the actor provides.

      Courses.Model.available(student)
      #=> [%{title: "Enrol", status: :available, reason: nil, says: nil},
      #    %{title: "Leave course", status: :unknown, reason: nil, says: nil},
      #    %{title: "Ask for a refund", status: :refused,
      #      reason: :nothing_paid, says: "You haven't paid for anything yet."}]

  The list is in `model.ex` order, and it has every state change the actor's
  access allows, whatever its status, so each renderer chooses:

    * `:available`: the decider would write events;
    * `:nothing_to_do`: it would accept and write nothing;
    * `:refused`: it refuses; `reason` is the decider's, `says` the model's
      words for it (a slice's `refusals` or the vocabulary's `message`) when
      it has some, else `nil`;
    * `:unknown`: it can't tell yet (fields the person hasn't said, a
      decider that raised), or the data couldn't be read (`reason`
      `:store_unavailable`). Worth offering: the real run decides.

  It's advice: what only the real run checks (uniqueness, races) can still
  refuse. datumo_live shows the first, the second and the last, and the
  refused ones only with `show_refused:`. MCP, HTTP and the CLI return them all.

  Options:

    * `values:` a row's values, the params each one is tried with (string or
      atom keys), so a row offers only what makes sense for it;
    * `only:` the titles to try, when not all of them.

  ## The switch

  The functions always work. Whether a screen shows the list is the app's
  choice, in its config, off unless it says so:

      config :courses, Datumo.Available,
        enabled: true,       # default false
        actors: [:student],  # default :all
        show_refused: false, # greyed out, with the words, when true
        row_cap: 20          # the most rows of one view to try

  `config/1` reads it, from the app the model's module belongs to, and
  `on?/2` says whether it's on for an actor.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @defaults [enabled: false, actors: :all, show_refused: false, row_cap: 20]

  @doc "The app's settings for the model, over the defaults. See the moduledoc."
  def config(model) when is_atom(model) do
    app = Application.get_application(model)
    Keyword.merge(@defaults, if(app, do: Application.get_env(app, __MODULE__, []), else: []))
  end

  @doc """
  Whether a screen shows `actor` what it can do: the app has it `enabled`,
  and `actors` is `:all` or names one the identity says `actor` is.
  `config` is `config(model)` unless given.
  """
  def on?(model, actor, config \\ nil) when is_atom(model) do
    config = config || config(model)

    config[:enabled] == true and
      case config[:actors] do
        :all ->
          true

        actors when is_list(actors) ->
          identity = model.__datumo_identity__()
          identity != nil and Enum.any?(actors, &(identity.allowed?(actor, &1) == true))
      end
  end

  @doc "What `actor` can do now. See the moduledoc."
  def list(%Model{} = model, store, identity, actor, opts \\ []) do
    only = Keyword.get(opts, :only)
    params = opts |> Keyword.get(:values, %{}) |> Map.new(fn {k, v} -> {to_string(k), v} end)

    for {_, %Slice{type: :state_change} = slice} <- Model.slices(model),
        only == nil or slice.name in only,
        Datumo.Entry.allowed?(identity, slice, actor) do
      model
      |> Datumo.Entry.try(store, identity, slice.name, params, actor)
      |> entry(model, slice)
    end
  end

  defp entry(:available, _model, slice), do: entry(slice, :available, nil, nil)
  defp entry(:nothing_to_do, _model, slice), do: entry(slice, :nothing_to_do, nil, nil)
  defp entry(:unknown, _model, slice), do: entry(slice, :unknown, nil, nil)

  defp entry({:refused, reason}, model, slice),
    do: entry(slice, :refused, reason, says(model, slice, reason))

  defp entry({:error, %Ecto.Changeset{}}, _model, slice),
    do: entry(slice, :unknown, :invalid_values, nil)

  defp entry({:error, reason}, _model, slice), do: entry(slice, :unknown, reason, nil)

  defp entry(%Slice{name: name}, status, reason, says),
    do: %{title: name, status: status, reason: reason, says: says}

  defp says(model, slice, reason) when is_atom(reason) do
    if Datumo.Vocabulary.message?(model, slice, reason),
      do: Datumo.Vocabulary.message(model, slice, reason)
  end

  defp says(_model, _slice, _reason), do: nil
end
