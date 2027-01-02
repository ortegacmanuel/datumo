defmodule Datumo.Menu do
  @moduledoc """
  Where an actor starts (since 0.7.61; derived only since 0.7.90): the
  views it reads and the state changes it may start without choosing
  anything first. Headless: a screen, the API, MCP or a CLI renders it
  (`datumo_live`'s home page does, and may show fewer of them).

      Courses.Model.menu(actor)
      #=> %{actor: :student, label: "Student",
      #     views: ["My courses", "Course catalogue"], actions: [],
      #     homes: [:student]}

  Who it is: the first of the model's actors (`actors do … end`, in order)
  that `actor` is, as the model's identity says (`allowed?(actor, :student)`).
  `homes` are all of them, so a screen can offer the others (`as: :admin`
  picks one). Nobody, or someone no declared actor matches, gets the public
  start: `actor: :public`. A model without actors has one start for
  everyone, `actor: nil`, built from every slice the actor may call.

  What's on it is derived from the model, never declared (`start/2`):

    * the views that need nothing from the caller: no `args:` in the model
      and no `args/1`, or a `scope/1` that fills them from the actor ("My
      courses");
    * the state changes that aren't about one thing: no id field (`id`,
      `*_id`) to fill ("Open course", not "Enroll student", which a view's
      rows lead to). `:public` ones only on the public start (since
      0.7.82): someone signed in isn't offered to register or to reset a
      password;

  the actor's own first (`access` its name), then `:signed_in`'s, then
  `:public`'s, each in the model's order (since 0.7.90), and only those the
  actor may call (`can?`). A home page that shows fewer chooses among
  these; it can't add to them. An actor's `home:` in the model (before
  0.7.90) no longer changes the start: `datumo_live` reads it as the home
  page's choice until the app's config says one.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc "See the moduledoc. `opts`: `as:` one of the actor's homes."
  def menu(%Model{} = model, identity, actor, opts \\ []) do
    homes =
      for a <- model.actors, a.name != :public, is?(identity, actor, a.name), do: a.name

    name =
      cond do
        model.actors == [] -> nil
        opts[:as] in homes -> opts[:as]
        homes != [] -> hd(homes)
        true -> :public
      end

    declared = Enum.find(model.actors, &(&1.name == name))
    callable = &Datumo.Entry.can?(model, identity, &1, actor)
    %{views: views, actions: actions} = start(model, name)

    %{
      actor: name,
      label: declared && declared.label,
      views: Enum.filter(views, callable),
      actions: Enum.filter(actions, callable),
      homes: homes
    }
  end

  defp is?(_identity, nil, _name), do: false
  defp is?(nil, _actor, _name), do: false
  defp is?(identity, actor, name), do: identity.allowed?(actor, name) == true

  @doc """
  What the actor named `name` starts from, before asking who's calling
  (see the moduledoc): `%{views: [title], actions: [title]}`, its own
  first, then `:signed_in`'s, then `:public`'s. `name` `nil` (a model
  without actors): every slice with `access`, in the model's order.
  `Datumo.Menu.menu/4` keeps the ones the caller may call; a home page
  (`datumo_live`) may show fewer, never others.
  """
  def start(%Model{} = model, name) do
    slices = for {_, %Slice{} = s} <- Model.slices(model), s.access != nil, do: s

    groups =
      case name do
        :public -> [:public]
        :signed_in -> [:signed_in, :public]
        name -> [name, :signed_in, :public]
      end

    ordered =
      if name == nil,
        do: slices,
        else: Enum.flat_map(groups, fn access -> Enum.filter(slices, &(&1.access == access)) end)

    %{
      views: for(%Slice{type: :state_view} = s <- ordered, needs_nothing?(s), do: s.name),
      actions:
        for(
          %Slice{type: :state_change} = s <- ordered,
          not about_one?(s),
          s.access != :public or name in [nil, :public],
          do: s.name
        )
    }
  end

  @doc """
  Whether a view needs nothing from its caller: no `args:` and no `args/1`,
  or a `scope/1` that fills them from the actor.
  """
  def needs_nothing?(%Slice{read_model: %{module: module, args: args}}) do
    Code.ensure_loaded(module)

    function_exported?(module, :scope, 1) or
      (asked(args, module) == [] and not function_exported?(module, :args, 1))
  end

  def needs_nothing?(_slice), do: false

  # What the server fills (`generated/1`) nobody is asked for.
  defp asked(args, module) do
    filled = Datumo.StateView.generated_names(module)
    Enum.reject(args || [], fn {name, _type} -> name in filled end)
  end

  @doc """
  Whether a state change is about one thing: its command has an id field
  (`id`, `*_id`) the caller fills, not one the server generates.
  """
  def about_one?(%Slice{command: %{module: module} = command}) do
    Code.ensure_loaded(module)

    generated =
      if function_exported?(module, :__datumo_generated__, 0),
        do: module.__datumo_generated__(),
        else: command.generated || []

    fields =
      case command do
        %{fields: fields} when is_list(fields) -> Keyword.keys(fields)
        _ -> module.__schema__(:fields)
      end

    Enum.any?(fields -- generated, &id?/1)
  end

  def about_one?(_slice), do: false

  @doc "Whether a field names a thing: `id`, or `*_id`."
  def id?(name), do: name == :id or String.ends_with?(to_string(name), "_id")
end
