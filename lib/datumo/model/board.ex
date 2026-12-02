defmodule Datumo.Model.Board do
  @moduledoc """
  The model as the board draws it, read from the `slice.json` files the
  eventmodelers.ai CLI writes (`.build-kit/.slices/<context>/<slice>/slice.json`),
  and its comparison with the model in code.

  `read/1` returns a `%Datumo.Model{}` with board titles and no modules. Per
  slice type (`sliceType`):

    * `STATE_CHANGE`: the command, and the events its command produces (an
      event whose dependencies have the command as `INBOUND`). Other events in
      the file are context (a scenario's `given`) and don't count.
    * `STATE_VIEW`: the read model, and the events it reads (its `INBOUND`
      events).
    * `AUTOMATION`: the processor, its to-do list (its `INBOUND` read model),
      the command and the events it produces.

  An element drawn as a **copy** of one in another slice (`elementCopy: true`:
  the same read model shown on another screen, the same command issued from
  another page) keeps the title of its original's slice in `copy_of`.

  Each slice keeps the board's `status`. `diff/2` compares a model in code
  with the board's **built** slices (`Done`, or no status), slice by slice, by
  name: a slice the board still has as `Created` isn't built yet, and an
  `Informational` one never will be, so neither is expected in the code.
  """

  alias Datumo.Model
  alias Datumo.Model.{Chapter, Element, Slice}

  @doc "Read every `slice.json` under `dir` into a model. An empty model when there are none."
  def read(dir) do
    jsons =
      for file <- Path.wildcard(Path.join(dir, "**/slice.json")),
          do: file |> File.read!() |> Jason.decode!()

    originals = originals(jsons)

    slices =
      for json <- jsons,
          slice = slice(json, originals),
          do: {json["chapter"] || json["context"], slice}

    chapters =
      slices
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {name, slices} ->
        %Chapter{name: name, slices: Enum.sort_by(slices, & &1.name)}
      end)

    %Model{name: Path.basename(dir), chapters: chapters}
  end

  defp slice(%{"sliceType" => "STATE_CHANGE"} = json, originals) do
    %Slice{
      name: json["title"],
      status: json["status"],
      type: :state_change,
      command: json |> commands() |> List.first() |> element(originals),
      produces: json |> produced() |> Enum.map(&element(&1, originals))
    }
  end

  defp slice(%{"sliceType" => "STATE_VIEW"} = json, originals) do
    read_model = json["readmodels"] |> List.wrap() |> List.first()
    reads = inbound(read_model, "EVENT")

    # A copy drawn without its events reads what its original reads.
    reads =
      if (reads == [] and read_model) && read_model["elementCopy"] == true,
        do: originals |> Map.get({:element, read_model["id"]}) |> inbound("EVENT"),
        else: reads

    %Slice{
      name: json["title"],
      status: json["status"],
      type: :state_view,
      read_model: element(read_model, originals),
      reads: Enum.sort(reads)
    }
  end

  defp slice(%{"sliceType" => "AUTOMATION"} = json, originals) do
    processor = json["processors"] |> List.wrap() |> List.first()

    %Slice{
      name: json["title"],
      status: json["status"],
      type: :automation,
      processor: element(processor, originals),
      todo: processor |> inbound("READMODEL") |> List.first(),
      command: json |> commands() |> List.first() |> element(originals),
      produces: json |> produced() |> Enum.map(&element(&1, originals))
    }
  end

  defp slice(_json, _originals), do: nil

  defp commands(json), do: List.wrap(json["commands"])

  defp produced(json) do
    commands = json |> commands() |> MapSet.new(& &1["title"])

    json["events"]
    |> List.wrap()
    |> Enum.filter(fn event ->
      Enum.any?(inbound(event, "COMMAND"), &MapSet.member?(commands, &1))
    end)
    |> Enum.sort_by(& &1["title"])
  end

  defp inbound(nil, _type), do: []

  defp inbound(element, type) do
    for dep <- List.wrap(element["dependencies"]),
        dep["type"] == "INBOUND" and dep["elementType"] == type,
        do: dep["title"]
  end

  defp element(nil, _originals), do: nil

  defp element(json, originals) do
    copy_of = if json["elementCopy"] == true, do: Map.get(originals, json["id"])
    %Element{name: json["title"], copy_of: copy_of}
  end

  # Every original element (not a copy), by id: the title of its slice, and
  # (under `{:element, id}`) the element itself. A copy drawn in another slice
  # carries its original's `id` (its own node is `linkedId`), so a copy can
  # name the slice its original lives in, and read what it reads.
  defp originals(jsons) do
    for json <- jsons,
        key <- ~w(commands readmodels processors events),
        element <- List.wrap(json[key]),
        element["elementCopy"] != true,
        pair <- [{element["id"], json["title"]}, {{:element, element["id"]}, element}],
        into: %{},
        do: pair
  end

  @doc """
  The differences between a model in code and the board's, as
  `{slice_name, message}`: slices on one side only, a different kind, and any
  part whose names differ (command, produced events, read model, events read,
  processor, to-do list). Chapters don't count: a slice can move between
  chapters without changing what it does.
  """
  def diff(%Model{} = code, %Model{} = board) do
    code_slices = Map.new(Model.slices(code), fn {_, s} -> {s.name, s} end)
    {built, unbuilt} = board |> Model.slices() |> Enum.split_with(fn {_, s} -> built?(s) end)
    board_slices = Map.new(built, fn {_, s} -> {s.name, s} end)
    statuses = Map.new(unbuilt, fn {_, s} -> {s.name, s.status} end)

    missing =
      for name <- Map.keys(board_slices) -- Map.keys(code_slices),
          do: {name, "#{name}: on the board, not in the model"}

    invented =
      for name <- Map.keys(code_slices) -- Map.keys(board_slices) do
        case statuses[name] do
          nil -> {name, "#{name}: in the model, not on the board"}
          status -> {name, "#{name}: in the model, but the board has it as #{status}, not Done"}
        end
      end

    differing =
      for {name, c} <- code_slices,
          b = board_slices[name],
          b != nil,
          message <- compare(c, b),
          do: {name, "#{name}: #{message}"}

    Enum.sort(missing ++ invented ++ differing)
  end

  defp built?(%Slice{status: status}), do: status in [nil, "Done"]

  defp compare(%Slice{type: t1}, %Slice{type: t2}) when t1 != t2,
    do: ["a #{kind(t1)} in the model, a #{kind(t2)} on the board"]

  defp compare(c, b) do
    [
      same("command", name(c.command), name(b.command)),
      same(
        "produces",
        c.produces |> Enum.map(& &1.name) |> Enum.sort(),
        b.produces |> Enum.map(& &1.name) |> Enum.sort()
      ),
      same("read model", name(c.read_model), name(b.read_model)),
      same("reads", Enum.sort(c.reads), Enum.sort(b.reads)),
      same("processor", name(c.processor), name(b.processor)),
      same("todo", if(c.todo == :none, do: nil, else: c.todo), b.todo)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp same(_what, value, value), do: nil

  defp same(what, code, board),
    do: "#{what} is #{inspect(code)} in the model, #{inspect(board)} on the board"

  defp name(nil), do: nil
  defp name(%Element{name: name}), do: name

  defp kind(type), do: type |> to_string() |> String.replace("_", " ")
end
