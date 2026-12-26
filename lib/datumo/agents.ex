defmodule Datumo.Agents do
  @moduledoc """
  Datumo's block in an app's `AGENTS.md`: the leaf contract, and where the
  rules of the locked Datumo version are (`deps/datumo/usage-rules.md`).

  The block sits between `<!-- datumo-start -->` and `<!-- datumo-end -->`,
  inside the `<!-- usage-rules-start -->` region the `usage_rules` package and
  Phoenix use. Writing it again replaces only the block:

    * a file with the block: the block is replaced;
    * a file with a `usage-rules` region (Phoenix's): the block goes at the
      region's end;
    * any other file: the region and the block are appended;
    * no file: one with the region and the block.

  `mix datumo.agents` writes it; `mix datumo.new` and `mix datumo.install`
  too. The `datumo_new` archive keeps a copy of the block and of `put/1`;
  Datumo's tests hold the two together.
  """

  @start "<!-- datumo-start -->"
  @stop "<!-- datumo-end -->"
  @region_start "<!-- usage-rules-start -->"
  @region_stop "<!-- usage-rules-end -->"

  @block """
  <!-- datumo-start -->
  ## Datumo

  This app is built with Datumo: its event model, `lib/<app>/model.ex`, is the
  truth, and the code is checked against it. Read
  [deps/datumo/usage-rules.md](deps/datumo/usage-rules.md) before changing a
  slice; `deps/datumo/usage-rules/` has the details (slices, scenarios,
  generators, events). They are the rules of the Datumo version in `mix.lock`.

  - Don't edit `model.ex`, a slice's `scenarios.ex`, a command's schema, an
    event's struct or `@derive`. The model changes through the generators
    (`mix datumo.gen.*`, `mix datumo.deprecate`, `mix datumo.retire`); the
    scenarios are the spec, a person's.
  - In a slice, write only its leaves: `mix datumo.leaves "<slice>"` lists
    them. A helper goes in its own module in the slice's folder.
  - If the slice needs anything else (a field, an event, a file outside its
    folder), stop and say which generator call or decision it needs.
  - A view reads only events told above it in `model.ex` (`:left_only`).
    Place new slices with `--after`/`--before`; never reorder to dodge it.
  - A slice is done when `mix datumo.done "<slice>"` passes.
  <!-- datumo-end -->
  """

  @doc "The block, markers included."
  def block, do: @block

  @doc """
  `content` (an `AGENTS.md`, or `nil` when there's none) with the block in
  its place.
  """
  def put(nil), do: region()

  def put(content) when is_binary(content) do
    cond do
      String.contains?(content, @start) and String.contains?(content, @stop) ->
        [before, rest] = String.split(content, @start, parts: 2)
        [_old, rest] = String.split(rest, @stop, parts: 2)
        before <> String.trim_trailing(@block, "\n") <> rest

      String.contains?(content, @region_stop) ->
        [before, rest] = String.split(content, @region_stop, parts: 2)
        String.trim_trailing(before) <> "\n\n" <> @block <> "\n" <> @region_stop <> rest

      true ->
        String.trim_trailing(content) <> "\n\n" <> region()
    end
  end

  @doc "Whether `content` already has the block as `put/1` writes it."
  def current?(nil), do: false
  def current?(content), do: put(content) == content

  defp region, do: @region_start <> "\n\n" <> @block <> "\n" <> @region_stop <> "\n"
end
