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
        fields, where the person goes next (`next`) and, when the app has
        `Datumo.Available` on, what they can do now (`available`); and its
        409s: the reasons its scenarios expect (`error`);
      * who may call: each operation's `access` (`x-datumo-access`) and, given
        `security_schemes:`, the schemes every non-public operation requires.

    A view's answer and its query parameters are the read model's own
    (`project/2`, `args/1`): they're described as free-form.

    Options: `:version` (the API's, `"0"` by default), `:server` (its URL,
    `/` by default; `Datumo.Web` passes where it's mounted), and
    `:security_schemes` (OpenAPI `securitySchemes`, by name).
    """

    alias Datumo.Model.Slice

    # Where the person goes next, and what they can do now (only when the
    # app turns `Datumo.Available` on): `Datumo.Transport.loop/5`.
    @next %{
      "oneOf" => [
        %{
          "type" => "object",
          "required" => ["view", "title", "args"],
          "properties" => %{
            "view" => %{"type" => "string"},
            "title" => %{"type" => "string"},
            "args" => %{"type" => "object"}
          }
        },
        %{
          "type" => "object",
          "required" => ["home"],
          "properties" => %{"home" => %{"const" => true}}
        }
      ]
    }

    @available %{
      "type" => "array",
      "items" => %{
        "type" => "object",
        "required" => ["title", "slug", "status"],
        "properties" => %{
          "title" => %{"type" => "string"},
          "slug" => %{"type" => ["string", "null"]},
          "status" => %{"enum" => ["available", "nothing_to_do", "refused", "unknown"]},
          "reason" => %{"type" => ["string", "null"]},
          "says" => %{"type" => ["string", "null"]}
        }
      }
    }

    @doc "The OpenAPI document of `model` (a module with `use Datumo.Model`)."
    def spec(model, opts \\ []) do
      datumo_model = model.__datumo_model__()
      schemes = Keyword.get(opts, :security_schemes, %{})

      slices = model |> Datumo.Transport.ordered() |> Enum.map(&elem(&1, 1))

      # In the model's order (since 0.7.103).
      paths =
        Jason.OrderedObject.new(
          for slice <- slices do
            slug = Datumo.Web.slug(slice.name)

            case slice.type do
              :state_change -> {"/commands/#{slug}", %{"post" => command(slice, schemes)}}
              :state_view -> {"/views/#{slug}", %{"get" => view(slice, schemes)}}
            end
          end
        )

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
      errors = Datumo.Transport.refusals(slice)

      error =
        if errors == [],
          do: %{"type" => "string"},
          else: %{"type" => "string", "enum" => errors}

      responses = %{
        "200" => json("The events written, and where the person goes next", events(slice)),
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
          "content" => %{
            "application/json" => %{
              "schema" => Datumo.Transport.command_schema(slice.command.module)
            }
          }
        },
        "responses" => Map.merge(common(slice), responses)
      }
      |> security(slice, schemes)
      |> deprecated(slice)
    end

    defp view(slice, schemes) do
      %{
        "operationId" => operation_id(slice),
        "summary" => slice.name,
        "description" =>
          "The query parameters are the read model's arguments " <>
            "(`#{inspect(slice.read_model.module)}`).",
        "x-datumo-access" => to_string(slice.access),
        "responses" =>
          Map.merge(common(slice), %{
            "200" => json("The view", Datumo.Transport.view_schema(slice))
          })
      }
      |> parameters(slice)
      |> security(slice, schemes)
      |> deprecated(slice)
    end

    # The read model's `args:`, as query parameters, when the model says them.
    defp parameters(operation, slice) do
      case Datumo.Transport.args_schema(slice) do
        nil ->
          operation

        %{"properties" => properties} ->
          Map.put(
            operation,
            "parameters",
            for {name, schema} <- Enum.sort(properties) do
              %{"name" => name, "in" => "query", "required" => false, "schema" => schema}
            end
          )
      end
    end

    defp deprecated(operation, %Slice{status: :deprecated} = slice) do
      operation
      |> Map.put("deprecated", true)
      |> Map.update(
        "description",
        "Deprecated#{Datumo.Model.Lifecycle.dates(slice)}.",
        &("Deprecated#{Datumo.Model.Lifecycle.dates(slice)}. " <> &1)
      )
    end

    defp deprecated(operation, _slice), do: operation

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
        "required" => ["events", "next"],
        "properties" => %{
          "events" => %{"type" => "array", "items" => items},
          "next" => @next,
          "available" => @available
        }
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
