defmodule Datumo.Rules.EventSpec do
  @moduledoc """
  Every event's type and tags match the board. The type is an event's title in
  some `slice.json`; its tags are that event's fields with `idAttribute: true`
  or `tag: true`, named as `Datumo.Event` names them (`orderId` → `order`).

  Only the app's events count: those whose module is under its namespace. With
  no board in the app, the rule has nothing to compare and passes.

  Pending entries: event types.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :event_spec

  @impl true
  def description, do: "every event's type and tags match its slice.json"

  @impl true
  def check(config) do
    board = board_events(config)

    if board == %{} do
      []
    else
      for spec <- specs(config.namespace), offence <- offences(spec, board), do: offence
    end
  end

  defp offences(%{type: type, tags: tags}, board) do
    case Map.fetch(board, type) do
      :error ->
        [{type, "#{type}: not on the board (renamed or invented)"}]

      {:ok, expected} ->
        if expected == MapSet.new(tags),
          do: [],
          else: [
            {type,
             "#{type}: tags #{inspect(Enum.sort(tags))}, the board says #{inspect(Enum.sort(expected))}"}
          ]
    end
  end

  defp specs(namespace) do
    structs =
      case Datumo.Event.__protocol__(:impls) do
        {:consolidated, structs} -> structs
        :not_consolidated -> Protocol.extract_impls(Datumo.Event, [Mix.Project.compile_path()])
      end

    for struct <- structs,
        String.starts_with?(inspect(struct), namespace <> "."),
        impl = Module.concat(Datumo.Event, struct),
        Code.ensure_loaded?(impl),
        function_exported?(impl, :spec, 0),
        do: impl.spec()
  end

  defp board_events(config) do
    for file <- Path.wildcard("#{Rules.board(config)}/**/slice.json"),
        event <- Rules.read_json!(file)["events"] || [],
        reduce: %{} do
      acc -> Map.put(acc, event["title"], tag_names(event["fields"] || []))
    end
  end

  defp tag_names(fields) do
    for field <- fields,
        f <- [field | field["subfields"] || []],
        f["idAttribute"] == true or f["tag"] == true,
        into: MapSet.new(),
        do: f["name"] |> String.replace_suffix("Id", "") |> Macro.underscore()
  end
end
