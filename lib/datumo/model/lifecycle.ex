defmodule Datumo.Model.Lifecycle do
  @moduledoc """
  What the transports and reports say about deprecated and retired slices
  (`Datumo.Model.status/2`), in one place: the dates as words, the HTTP
  headers of a deprecated slice, and two reports on retired events.

  The reports are information, not rules: nothing fails because of them.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc ~S'''
  A slice's dates as a phrase, `""` when it has none:
  `" (since 2026-12-10, sunset 2027-03-01)"`.
  '''
  def dates(%Slice{since: since, sunset: sunset}) do
    case Enum.reject([since && "since #{since}", sunset && "sunset #{sunset}"], &is_nil/1) do
      [] -> ""
      parts -> " (" <> Enum.join(parts, ", ") <> ")"
    end
  end

  @doc """
  The headers a deprecated slice's responses carry: `Deprecation` (RFC 9745:
  `@<unix time>` of `since`, or `true` without it) and `Sunset` (RFC 8594, an
  HTTP date), when set. `[]` for any other slice.
  """
  def headers(%Slice{status: :deprecated} = slice) do
    deprecation =
      case slice.since do
        nil -> "true"
        date -> "@" <> to_string(unix(date))
      end

    [{"deprecation", deprecation}] ++
      if(slice.sunset, do: [{"sunset", http_date(slice.sunset)}], else: [])
  end

  def headers(%Slice{}), do: []

  @doc "Whether a deprecated slice's `sunset` is before `today`."
  def past_sunset?(%Slice{status: :deprecated, sunset: %Date{} = sunset}, today),
    do: Date.compare(sunset, today) == :lt

  def past_sunset?(%Slice{}, _today), do: false

  @doc "The deprecated slices of a model, each with its chapter name."
  def deprecated(%Model{} = model),
    do: for({_, %Slice{status: :deprecated}} = pair <- Model.slices(model), do: pair)

  @doc """
  For each retired event type, the live views that still read it, by type:
  `%{"PlotSurveyed" => ["Plot map"], "PlotRetagged" => []}`. Who reads the
  past; an empty list means no view folds those facts any more.
  """
  def readers_of_retired(%Model{} = model) do
    views = for {_, %Slice{type: :state_view} = s} <- Model.slices(model), do: s

    Map.new(model.retired, fn r ->
      {r.type, for(v <- views, r.type in v.reads, do: v.name)}
    end)
  end

  @doc """
  The live views every event they read is retired: they may be dead, or meant
  to show history. Names only.
  """
  def past_only_views(%Model{} = model) do
    retired = MapSet.new(model.retired, & &1.type)

    for {_, %Slice{type: :state_view, reads: [_ | _] = reads} = s} <- Model.slices(model),
        Enum.all?(reads, &MapSet.member?(retired, &1)),
        do: s.name
  end

  defp unix(%Date{} = date),
    do: date |> DateTime.new!(~T[00:00:00], "Etc/UTC") |> DateTime.to_unix()

  @days ~w(Mon Tue Wed Thu Fri Sat Sun)
  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  defp http_date(%Date{} = date) do
    day = Enum.at(@days, Date.day_of_week(date) - 1)
    month = Enum.at(@months, date.month - 1)
    dd = date.day |> Integer.to_string() |> String.pad_leading(2, "0")
    "#{day}, #{dd} #{month} #{date.year} 00:00:00 GMT"
  end
end
