defmodule Datumo.Transport do
  @moduledoc """
  What every way into the model shares (`Datumo.Web`, `Datumo.MCP`): the
  slices that can be called and their slugs, a command's fields as JSON
  Schema, a view's args from what the caller sent, and events and errors as
  JSON.

  A slice can be called from outside when it's a state change or a state
  view and declares an `access`; one without `access` isn't there at all.
  """

  alias Datumo.Model.Slice

  @doc "A slice's slug: its title in lower case, ASCII, words joined by `-`."
  def slug(title) do
    title
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace(~r/['’]/u, "")
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  @doc """
  The slices of `model` (a module with `use Datumo.Model`) that can be
  called, by slug. Raises if two share a slug.
  """
  def slices(model) do
    Code.ensure_loaded!(model)

    for {_chapter, %Slice{access: access, type: type} = slice} <-
          Datumo.Model.slices(model.__datumo_model__()),
        access != nil,
        type in [:state_change, :state_view],
        reduce: %{} do
      acc ->
        slug = slug(slice.name)

        if Map.has_key?(acc, slug),
          do: raise(ArgumentError, "two slices share the slug #{inspect(slug)}")

        Map.put(acc, slug, slice)
    end
  end

  @doc """
  The slugs of `model`'s retired state changes and views (tombstones): a
  call to one is answered "gone" (410 on the web), not "unknown".
  """
  def retired_slugs(model) do
    Code.ensure_loaded!(model)

    for {_chapter, %Slice{type: type} = slice} <-
          Datumo.Model.tombstones(model.__datumo_model__()),
        type in [:state_change, :state_view],
        into: MapSet.new(),
        do: slug(slice.name)
  end

  @doc """
  Whether `actor` may call `slice`, as the model's entry checks it: a
  `:public` slice, anyone; otherwise the identity module's `allowed?/2`.
  """
  def allowed?(_identity, %Slice{access: :public}, _actor), do: true
  def allowed?(_identity, %Slice{access: nil}, _actor), do: false
  def allowed?(_identity, _slice, nil), do: false
  def allowed?(nil, _slice, _actor), do: false
  def allowed?(identity, %Slice{access: access}, actor), do: identity.allowed?(actor, access)

  @doc """
  A command's body as JSON Schema: its fields and their Ecto types, required
  unless the command names them `optional:`, without the ones the server
  fills (`generated:`).
  """
  def command_schema(module) do
    Code.ensure_loaded!(module)
    generated = exported(module, :__datumo_generated__)
    optional = exported(module, :__datumo_optional__)
    fields = module.__schema__(:fields) -- [:id | generated]

    %{
      "type" => "object",
      "properties" =>
        Map.new(fields, &{to_string(&1), type(module, &1, module.__schema__(:type, &1))}),
      "required" => for(f <- fields, f not in optional, do: to_string(f))
    }
  end

  @doc """
  A view's answer as JSON Schema, from its read model's shape in the model
  (`returns:`, `fields:`): an array of row objects, or a row object or null.
  `%{}` (anything) when the model doesn't say.
  """
  def view_schema(%Slice{read_model: %{returns: nil}}), do: %{}

  def view_schema(%Slice{read_model: %{returns: returns, fields: fields}}) do
    row =
      case fields do
        nil -> %{"type" => "object"}
        fields -> %{"type" => "object", "properties" => properties(fields)}
      end

    case returns do
      :list -> %{"type" => "array", "items" => row}
      :one -> Map.put(row, "type", ["object", "null"])
    end
  end

  @doc """
  A view's arguments as JSON Schema (an object of the read model's `args:`,
  as the model declares them), or `nil` when the model doesn't say.
  """
  def args_schema(%Slice{read_model: %{args: nil}}), do: nil

  def args_schema(%Slice{read_model: %{args: args}}),
    do: %{"type" => "object", "properties" => properties(args)}

  defp properties(fields),
    do: Map.new(fields, fn {name, type} -> {to_string(name), type(nil, name, type)} end)

  @doc """
  The reasons a state change's scenarios expect its decider to refuse with.
  """
  def refusals(%Slice{} = slice), do: Datumo.Model.expected_refusals(slice)

  @doc """
  A view's args from the params the caller sent (string keys): the read
  model's `args/1` when it has one; otherwise the params, or `nil` when
  there are none.
  """
  def view_args(%Slice{read_model: %{module: read_model}}, params) do
    Code.ensure_loaded!(read_model)

    cond do
      Datumo.Exported.exported?(read_model, :args, 1) -> read_model.args(params)
      params == %{} -> nil
      true -> params
    end
  end

  @doc "An event as JSON: `%{type, data}`."
  def event(event) do
    %{type: type, data: data} = Datumo.Event.to_event(event)
    %{type: type, data: data}
  end

  @doc "A changeset's errors, by field, with their values filled in."
  def errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end

  defp type(_module, _field, t) when t in [:string, :binary_id], do: %{"type" => "string"}
  defp type(_module, _field, :integer), do: %{"type" => "integer"}
  defp type(_module, _field, t) when t in [:float, :decimal], do: %{"type" => "number"}
  defp type(_module, _field, :boolean), do: %{"type" => "boolean"}
  defp type(_module, _field, :map), do: %{"type" => "object"}
  defp type(_module, _field, :date), do: %{"type" => "string", "format" => "date"}
  defp type(_module, _field, :time), do: %{"type" => "string", "format" => "time"}

  defp type(_module, _field, t)
       when t in [:utc_datetime, :utc_datetime_usec, :naive_datetime, :naive_datetime_usec],
       do: %{"type" => "string", "format" => "date-time"}

  defp type(module, field, {:array, t}),
    do: %{"type" => "array", "items" => type(module, field, t)}

  defp type(module, field, {:parameterized, {Ecto.Enum, _}}), do: enum(module, field)
  defp type(module, field, {:parameterized, Ecto.Enum, _}), do: enum(module, field)
  defp type(_module, _field, {:parameterized, {Ecto.Embedded, _}}), do: %{"type" => "object"}
  defp type(_module, _field, {:parameterized, Ecto.Embedded, _}), do: %{"type" => "object"}
  defp type(_module, _field, _other), do: %{}

  defp enum(module, field),
    do: %{"type" => "string", "enum" => Enum.map(Ecto.Enum.values(module, field), &to_string/1)}

  defp exported(module, fun),
    do: if(Datumo.Exported.exported?(module, fun, 0), do: apply(module, fun, []), else: [])
end
