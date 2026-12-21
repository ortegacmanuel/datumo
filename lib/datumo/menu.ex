defmodule Datumo.Menu do
  @moduledoc """
  What an actor finds on its home (since 0.7.61): the state of things as it
  sees it, and the choices it may start from there. Headless: a screen, the
  API, MCP or a CLI renders it (`datumo_live`'s home does).

      Courses.Model.menu(actor)
      #=> %{actor: :student, label: "Student",
      #     views: ["My courses", "Course catalogue"], actions: [],
      #     homes: [:student]}

  Who it is: the first of the model's actors (`actors do … end`, in order)
  that `actor` is, as the model's identity says (`allowed?(actor, :student)`).
  `homes` are all of them, so a screen can offer the others (`as: :admin`
  picks one). Nobody, or someone no declared actor matches, gets the public
  home: `actor: :public`. A model without actors has one home for everyone,
  `actor: nil`, built from every slice the actor may call.

  What's on it: the actor's `home:` when the model says one, else the
  default:

    * the views whose `access` is the actor's (or `:public`) that need
      nothing from the caller: no `args:` in the model and no `args/1`, or a
      `scope/1` that fills them from the actor ("My courses");
    * the state changes whose `access` is the actor's that aren't about one
      thing: no id field (`id`, `*_id`) to fill ("Open course", not "Enroll
      student", which a view's rows lead to). `:public` ones only on the
      public home (since 0.7.82): someone signed in isn't offered to
      register or to reset a password. A `home:` that lists one keeps it.

  Either way only slices the actor may call (`can?`): the model decides
  access, a home only chooses what to show.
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

    {views, actions} =
      case declared do
        %{home: %{views: views, actions: actions}} ->
          {Enum.filter(views, callable), Enum.filter(actions, callable)}

        _ ->
          default(model, name, callable)
      end

    %{
      actor: name,
      label: declared && declared.label,
      views: views,
      actions: actions,
      homes: homes
    }
  end

  defp is?(_identity, nil, _name), do: false
  defp is?(nil, _actor, _name), do: false
  defp is?(identity, actor, name), do: identity.allowed?(actor, name) == true

  defp default(model, name, callable) do
    slices =
      for {_, %Slice{access: access} = s} <- Model.slices(model),
          access != nil,
          name == nil or access in [name, :public],
          callable.(s.name),
          do: s

    {for(%Slice{type: :state_view} = s <- slices, needs_nothing?(s), do: s.name),
     for(
       %Slice{type: :state_change} = s <- slices,
       not about_one?(s),
       s.access != :public or name in [nil, :public],
       do: s.name
     )}
  end

  @doc """
  Whether a view needs nothing from its caller: no `args:` and no `args/1`,
  or a `scope/1` that fills them from the actor.
  """
  def needs_nothing?(%Slice{read_model: %{module: module, args: args}}) do
    Code.ensure_loaded(module)

    function_exported?(module, :scope, 1) or
      (args in [nil, []] and not function_exported?(module, :args, 1))
  end

  def needs_nothing?(_slice), do: false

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
