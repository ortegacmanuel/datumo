if Code.ensure_loaded?(Plug) do
  defmodule Datumo.Web.OpenAPI do
    @moduledoc """
    The OpenAPI 3.1 description of a model's routes on `Datumo.Web`, built
    from the model alone. `Datumo.Web` serves it at `GET /openapi.json`.

    What it can say, it takes from the model:

      * a command's body: its fields and their Ecto types, required unless
        the command names them `optional:`, **without** the fields the server
        fills (`generated:`): a caller can't send them;
      * a command's answer: the events its slice `produces`, each with its
        fields; and its 409s: the reasons its scenarios expect (`error`);
      * who may call: each operation's `access` (`x-datumo-access`) and, given
        `security_schemes:`, the schemes every non-public operation requires.

    A view's answer and its query parameters are the read model's own
    (`project/2`, `args/1`): they're described as free-form.

    Options: `:version` (the API's, `"0"` by default), `:server` (its URL,
    `/` by default; `Datumo.Web` passes where it's mounted), and
    `:security_schemes` (OpenAPI `securitySchemes`, by name).
    """

    alias Datumo.Model.Slice

    @doc "The OpenAPI document of `model` (a module with `use Datumo.Model`)."
    def spec(model, opts \\ []) do
      datumo_model = model.__datumo_model__()
      schemes = Keyword.get(opts, :security_schemes, %{})

      slices =
        for {_chapter, %Slice{access: access} = s} <- Datumo.Model.slices(datumo_model),
            access != nil,
            s.type in [:state_change, :state_view],
            do: s

      paths =
        for slice <- slices, into: %{} do
          slug = Datumo.Web.slug(slice.name)

          case slice.type do
            :state_change -> {"/commands/#{slug}", %{"post" => command(slice, schemes)}}
            :state_view -> {"/views/#{slug}", %{"get" => view(slice, schemes)}}
          end
        end

      components = %{"schemas" => %{"Error" => error_schema()}}

      components =
        if schemes == %{},
          do: components,
          else: Map.put(components, "securitySchemes", stringify(schemes))

      %{
        "openapi" => "3.1.0",
        "info" => %{"title" => datumo_model.name, "version" => Keyword.get(opts, :version, "0")},
        "servers" => [%{"url" => Keyword.get(opts, :server, "/")}],
        "paths" => paths,
        "components" => components
      }
    end

    defp command(slice, schemes) do
      errors = errors(slice)

      error =
        if errors == [],
          do: %{"type" => "string"},
          else: %{"type" => "string", "enum" => errors}

      responses = %{
        "200" => json("The events written", events(slice)),
        "409" =>
          json("The decider said no", %{
            "type" => "object",
            "required" => ["error"],
            "properties" => %{"error" => error}
          }),
        "422" =>
          json("The params don't make a command", %{
            "type" => "object",
            "properties" => %{
              "errors" => %{
                "type" => "object",
                "additionalProperties" => %{"type" => "array", "items" => %{"type" => "string"}}
              }
            }
          })
      }

      %{
        "operationId" => operation_id(slice),
        "summary" => slice.name,
        "x-datumo-access" => to_string(slice.access),
        "requestBody" => %{
          "required" => true,
          "content" => %{"application/json" => %{"schema" => body(slice.command.module)}}
        },
        "responses" => Map.merge(common(slice), responses)
      }
      |> security(slice, schemes)
    end

    defp view(slice, schemes) do
      %{
        "operationId" => operation_id(slice),
        "summary" => slice.name,
        "description" =>
          "The query parameters are the read model's arguments " <>
            "(`#{inspect(slice.read_model.module)}`).",
        "x-datumo-access" => to_string(slice.access),
        "responses" => Map.merge(common(slice), %{"200" => json("The view", %{})})
      }
      |> security(slice, schemes)
    end

    defp common(slice) do
      base = %{"503" => ref("The store can't be reached")}

      if slice.access == :public,
        do: base,
        else: Map.merge(base, %{"401" => ref("No one is calling"), "403" => ref("Not allowed")})
    end

    defp security(op, %Slice{access: :public}, _schemes), do: op
    defp security(op, _slice, schemes) when schemes == %{}, do: op

    defp security(op, _slice, schemes),
      do: Map.put(op, "security", for(name <- Map.keys(schemes), do: %{to_string(name) => []}))

    defp body(module) do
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

    defp events(slice) do
      variants =
        for %{name: name, module: module} <- slice.produces do
          %{
            "type" => "object",
            "required" => ["type", "data"],
            "properties" => %{"type" => %{"const" => name}, "data" => event_data(module)}
          }
        end

      items = if length(variants) == 1, do: hd(variants), else: %{"oneOf" => variants}

      %{
        "type" => "object",
        "required" => ["events"],
        "properties" => %{"events" => %{"type" => "array", "items" => items}}
      }
    end

    defp event_data(module) do
      if module && Code.ensure_loaded?(module) &&
           Datumo.Exported.exported?(module, :__struct__, 0) do
        fields = module.__struct__() |> Map.from_struct() |> Map.keys()
        %{"type" => "object", "properties" => Map.new(fields, &{to_string(&1), %{}})}
      else
        %{"type" => "object"}
      end
    end

    defp errors(%Slice{scenarios: scenarios}) do
      for %{error: error} <- scenarios || [], error != nil, uniq: true, do: to_string(error)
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
      do: %{
        "type" => "string",
        "enum" => Enum.map(Ecto.Enum.values(module, field), &to_string/1)
      }

    defp exported(module, fun),
      do: if(Datumo.Exported.exported?(module, fun, 0), do: apply(module, fun, []), else: [])

    defp operation_id(slice),
      do:
        slice.name
        |> Datumo.Web.slug()
        |> String.split("-")
        |> Enum.map_join(&String.capitalize/1)

    defp json(description, schema),
      do: %{
        "description" => description,
        "content" => %{"application/json" => %{"schema" => schema}}
      }

    defp ref(description), do: json(description, %{"$ref" => "#/components/schemas/Error"})

    defp error_schema,
      do: %{
        "type" => "object",
        "required" => ["error"],
        "properties" => %{"error" => %{"type" => "string"}}
      }

    defp stringify(map) when is_map(map),
      do: Map.new(map, fn {k, v} -> {to_string(k), stringify(v)} end)

    defp stringify(v) when is_atom(v) and not is_boolean(v) and not is_nil(v), do: to_string(v)
    defp stringify(v), do: v
  end
end
