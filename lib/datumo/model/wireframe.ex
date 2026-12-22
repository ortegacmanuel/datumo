defmodule Datumo.Model.Wireframe do
  @moduledoc """
  A screen's wireframe, worked out from the model (since 0.7.85): what the
  person looks at and what they type at one step of the timeline. Not a
  design: enough to see, on an event model, where data is read and where it
  is entered. `Datumo.Model.Diagram` and the IDE draw it in the top lane of
  a step that names a `screen` (`Datumo.Model.screen/1`).

  A step's wireframe is a list of rows:

    * `{:title, text}`: the screen's name and who it's for;
    * `{:cols, names}` then `:cell` rows: a list view's table;
    * `{:fact, name}`: a field of a view of one record;
    * `{:input, name}`: a field the person types;
    * `{:note, text}`: a remark (fields set by the system, shape not
      declared, a screen in another chapter);
    * `{:button, text}`: the command's button, or `"Lend →"` on a view whose
      screen leads to a command on another screen.

  Ids the screen carries over (`Datumo.Model.screens/1`, `:carried`) aren't
  drawn: as in Adam Dymitruk's notation, they travel with the screen, not on
  the form. The hand-over is the button and the arrow to the next screen
  (`arrows/2`).
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @max_inputs 5
  @max_links 2

  @doc "What every step's wireframe needs, computed once per model."
  def context(%Model{} = model) do
    by_name =
      for {_, s} <- Model.slices(model), s.type != :repeat, into: %{}, do: {s.name, s}

    origins =
      for screen <- Model.screens(model),
          c <- screen.commands,
          into: %{},
          do: {{screen.name, c.title}, c.fields}

    # command title → [{screen, chapter}] it is on
    on =
      for {chapter, step} <- Model.steps(model),
          screen = Map.get(step, :screen),
          screen != nil and step.status != :retired,
          %Slice{type: :state_change} = s <- [original(step, by_name)],
          reduce: %{} do
        acc -> Map.update(acc, s.name, [{screen, chapter}], &Enum.uniq(&1 ++ [{screen, chapter}]))
      end

    leads = Enum.group_by(Datumo.Loop.leads_to(model), & &1.view, & &1.command)

    %{by_name: by_name, origins: origins, on: on, leads: leads}
  end

  @doc "The slice a step shows: itself, or a repeat's original."
  def original(%Slice{type: :repeat, repeats: title}, by_name), do: by_name[title]
  def original(%Slice{} = s, _by_name), do: s

  @doc """
  The rows of `step`'s wireframe (a slice or a repeat with a screen), drawn
  in `chapter`. `[]` for a step without a screen.
  """
  def rows(%Slice{} = step, chapter, ctx) do
    case {Map.get(step, :screen), original(step, ctx.by_name)} do
      {nil, _} -> []
      {_, nil} -> []
      {screen, s} -> [{:title, title(screen, s)} | body(s, screen, chapter, ctx)]
    end
  end

  @doc """
  Where the person goes from `step`'s screen: `[{command, screen, chapter}]`,
  the commands its view leads to (`Datumo.Loop.leads_to/1`) on a screen of
  their own. A command on the same screen is offered in place: no arrow.
  """
  def arrows(%Slice{} = step, ctx) do
    with screen when screen != nil <- Map.get(step, :screen),
         %Slice{type: :state_view} = s <- original(step, ctx.by_name) do
      for command <- Map.get(ctx.leads, s.name, []),
          {to, chapter} <- Map.get(ctx.on, command, []),
          to != screen,
          do: {command, to, chapter}
    else
      _ -> []
    end
  end

  defp title(screen, %Slice{access: nil}), do: screen
  defp title(screen, %Slice{access: access}), do: "#{screen} · #{access}"

  defp body(%Slice{type: :state_view, read_model: rm} = s, screen, chapter, ctx) do
    fields = for f <- (rm && rm.fields) || [], do: elem(f, 0)

    shape =
      case rm && rm.returns do
        :list when fields != [] -> [{:cols, Enum.take(fields, 3)}, :cell, :cell]
        :list -> [:cell, :cell]
        :one when fields != [] -> for f <- Enum.take(fields, 4), do: {:fact, f}
        _ -> [{:note, "shape not declared"}]
      end

    step = Map.put(s, :screen, screen)
    goes = step |> arrows(ctx) |> Enum.group_by(&elem(&1, 0))

    links =
      for {command, targets} <- Enum.take(goes, @max_links) do
        away = for {_, to, c} <- targets, c != chapter, do: {:note, "→ «#{to}» (#{c})"}
        [{:button, command <> " →"} | away]
      end

    shape ++ List.flatten(links)
  end

  defp body(%Slice{type: :state_change} = s, screen, _chapter, ctx) do
    fields =
      ctx.origins[{screen, s.name}] ||
        for {name, type} <- (s.command && s.command.fields) || [],
            do: %{name: name, type: type, origin: :typed, optional: false, from: []}

    typed = Enum.filter(fields, &(&1.origin == :typed))
    generated = Enum.count(fields, &(&1.origin == :generated))

    Enum.concat([
      if(fields == [], do: [{:note, "fields not declared"}], else: []),
      for(f <- Enum.take(typed, @max_inputs), do: {:input, f.name}),
      if(length(typed) > @max_inputs,
        do: [{:note, "+#{length(typed) - @max_inputs} more"}],
        else: []
      ),
      if(generated > 0, do: [{:note, "+#{generated} set by the system"}], else: []),
      [{:button, s.name}]
    ])
  end

  defp body(_slice, _screen, _chapter, _ctx), do: []
end
