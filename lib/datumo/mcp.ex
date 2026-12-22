defmodule Datumo.MCP do
  @moduledoc """
  The model as an MCP server (Model Context Protocol): each command and each
  view a tool, called through the model's entry point (`Datumo.Entry`), so an
  agent is checked exactly as a screen or a request is. Every slice with
  `access` is a tool, whether it names a `screen` or not: a screen is the
  page a person sees, not a channel.

  This module is the protocol alone, JSON-RPC 2.0 messages in and out, with
  no transport. `Datumo.MCP.Plug` serves it over HTTP (Streamable HTTP);
  `handle/3` is there for any other.

  ## Tools

    * a **command** is a tool named by its slice's slug (`Datumo.Transport`):
      its input is the command's fields, without the ones the server fills;
      its result, the events written (`{"events": [{"type", "data"}]}`),
      where the person goes next (`"next"`) and, with `Datumo.Available` on,
      what they can do now (`"available"`; `Datumo.Transport.loop/5`).
    * a **view** is a read-only tool named by its slug: its input is the read
      model's args, as `Datumo.Web` takes them from the query string; its
      result, `{"view": …}` (`null` when there's nothing, or nothing the
      caller may see).

  `tools/list` gives only the tools the caller may call (`:public` ones to
  anyone; the rest as the identity module's `allowed?/2` says). Slices that
  declare no `access` aren't tools.

  When the decider says no, the params don't make a command, the caller may
  not call the tool or the store can't be reached, the result is a tool
  error (`isError: true`) with `{"error": reason, "message": words}` (and
  `"errors"` by field for bad params; the words are the model's vocabulary's,
  `Datumo.Vocabulary.message/3`), so the agent can read it and try again. An unknown tool
  is a protocol error.
  """

  alias Datumo.Model.Slice

  @versions ["2025-11-25", "2025-06-18", "2025-03-26"]

  @doc "The protocol versions this server speaks, newest first."
  def protocol_versions, do: @versions

  @doc """
  Answers one JSON-RPC message (already decoded) from `actor`, on `model` (a
  module with `use Datumo.Model`): `{:reply, response}` for a request,
  `:noreply` for a notification or a response.

  `actor` is who is calling, as the identity module would say; never
  `:system`.
  """
  def handle(model, message, actor)

  def handle(_model, _message, :system),
    do: raise(ArgumentError, "an MCP client can't be :system")

  def handle(model, %{"jsonrpc" => "2.0", "method" => method, "id" => id} = message, actor)
      when is_binary(method) and (is_binary(id) or is_integer(id)) do
    params = Map.get(message, "params") || %{}

    reply =
      if is_map(params),
        do: request(model, method, params, actor),
        else: {:error, -32602, "params must be an object"}

    case reply do
      {:ok, result} -> {:reply, %{"jsonrpc" => "2.0", "id" => id, "result" => result}}
      {:error, code, message} -> {:reply, error(id, code, message)}
    end
  end

  # A notification (`notifications/initialized`, `notifications/cancelled`…)
  # or a response to a request this server never sends: nothing to answer.
  def handle(_model, %{"jsonrpc" => "2.0", "method" => method}, _actor) when is_binary(method),
    do: :noreply

  def handle(_model, %{"jsonrpc" => "2.0", "id" => _} = message, _actor)
      when is_map_key(message, "result") or is_map_key(message, "error"),
      do: :noreply

  def handle(_model, message, _actor) do
    id = if is_map(message), do: Map.get(message, "id")
    id = if is_binary(id) or is_integer(id), do: id
    {:reply, error(id, -32600, "not a JSON-RPC 2.0 request")}
  end

  @doc "A JSON-RPC error response."
  def error(id, code, message),
    do: %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}

  defp request(model, "initialize", params, _actor) do
    asked = params["protocolVersion"]
    version = if asked in @versions, do: asked, else: hd(@versions)

    {:ok,
     %{
       "protocolVersion" => version,
       "capabilities" => %{"tools" => %{"listChanged" => false}},
       "serverInfo" => %{"name" => model.__datumo_model__().name, "version" => app_version()},
       "instructions" =>
         "Each tool is a slice of the #{model.__datumo_model__().name} model: " <>
           "a command writes events when its decider agrees; a view reads. " <>
           "A refused command answers {\"error\": reason}: read it before trying again."
     }}
  end

  defp request(_model, "ping", _params, _actor), do: {:ok, %{}}

  defp request(model, "tools/list", _params, actor) do
    identity = model.__datumo_identity__()

    tools =
      for {slug, slice} <- Enum.sort(Datumo.Transport.slices(model)),
          Datumo.Transport.allowed?(identity, slice, actor),
          do: tool(slug, slice)

    {:ok, %{"tools" => tools}}
  end

  defp request(model, "tools/call", %{"name" => name} = params, actor) when is_binary(name) do
    arguments = Map.get(params, "arguments") || %{}

    case Datumo.Transport.slices(model) do
      %{^name => slice} when is_map(arguments) -> {:ok, call(model, slice, arguments, actor)}
      %{^name => _} -> {:error, -32602, "arguments must be an object"}
      _ -> missing(model, name)
    end
  end

  defp request(_model, "tools/call", _params, _actor),
    do: {:error, -32602, "tools/call needs a tool name"}

  defp request(_model, method, _params, _actor),
    do: {:error, -32601, "method not found: #{method}"}

  # A retired slice is gone, not unknown; nothing names what replaced it.
  defp missing(model, name) do
    if MapSet.member?(Datumo.Transport.retired_slugs(model), name),
      do: {:error, -32602, "retired tool: #{name}"},
      else: {:error, -32602, "unknown tool: #{name}"}
  end

  defp tool(slug, %Slice{type: :state_change} = slice) do
    produces = Enum.map_join(slice.produces, ", ", & &1.name)
    refusals = Datumo.Transport.refusals(slice)

    description =
      "Command «#{slice.name}». Writes #{produces} when its decider agrees." <>
        if(refusals == [],
          do: "",
          else: " It may refuse with: #{Enum.join(refusals, ", ")}."
        )

    %{
      "name" => slug,
      "title" => slice.name,
      "description" => deprecated(slice) <> description,
      "inputSchema" => Datumo.Transport.command_schema(slice.command.module),
      "annotations" => %{
        "readOnlyHint" => false,
        "idempotentHint" => false,
        "openWorldHint" => false
      }
    }
  end

  defp tool(slug, %Slice{type: :state_view} = slice) do
    %{
      "name" => slug,
      "title" => slice.name,
      "description" =>
        deprecated(slice) <>
          "View «#{slice.name}» (read-only). Its arguments are the read model's " <>
          "(#{inspect(slice.read_model.module)}); none when it reads what belongs to the caller.",
      "inputSchema" => Datumo.Transport.args_schema(slice) || %{"type" => "object"},
      "annotations" => %{"readOnlyHint" => true, "openWorldHint" => false}
    }
  end

  defp deprecated(%Slice{status: :deprecated} = slice),
    do: "Deprecated#{Datumo.Model.Lifecycle.dates(slice)}. "

  defp deprecated(%Slice{}), do: ""

  defp call(model, %Slice{type: :state_change, name: name} = slice, arguments, actor) do
    case model.execute(name, arguments, actor) do
      {:ok, events} ->
        model
        |> Datumo.Transport.loop(slice, arguments, events, actor)
        |> Map.put("events", Enum.map(events, &Datumo.Transport.event/1))
        |> ok()

      {:error, %Ecto.Changeset{} = cs} ->
        refused(%{
          "error" => "invalid_params",
          "errors" => Datumo.Vocabulary.errors(model, slice, cs)
        })

      {:error, reason} ->
        refused(%{
          "error" => reason(reason, actor),
          "message" => Datumo.Vocabulary.message(model, slice, reason)
        })
    end
  end

  defp call(model, %Slice{type: :state_view, name: name} = slice, arguments, actor) do
    case model.read(name, Datumo.Transport.view_args(slice, arguments), actor) do
      {:error, reason}
      when reason in [:forbidden, :unknown_slice, :retired_slice, :store_unavailable] ->
        refused(%{
          "error" => reason(reason, actor),
          "message" => Datumo.Vocabulary.message(model, slice, reason)
        })

      view ->
        ok(%{"view" => view})
    end
  end

  defp reason(:forbidden, nil), do: "unauthorized"
  defp reason(reason, _actor), do: reason

  defp ok(result), do: result(result, false)
  defp refused(result), do: result(result, true)

  # As JSON, the same whichever transport carries it.
  defp result(structured, error?) do
    text = Jason.encode!(structured)

    %{
      "content" => [%{"type" => "text", "text" => text}],
      "structuredContent" => Jason.decode!(text),
      "isError" => error?
    }
  end

  defp app_version do
    case Application.spec(:datumo, :vsn) do
      nil -> "0"
      vsn -> to_string(vsn)
    end
  end
end
