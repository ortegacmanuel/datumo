# Changelog

## 0.2.0 (2026-11-30)

Slices stop naming the store.

### Changed (touches your slices)

- **Queries are `Datumo.Query`**, not `Fact.QueryItem`. The functions are the
  same (`types/1,2`, `tags/1,2`, `data/1,2`, `join/1`), so it's a rename in
  every `query/1`, `next_query/1` and `append_condition/1`:

      sed -i 's/Fact\.QueryItem\./Datumo.Query./g' $(grep -rl 'Fact\.QueryItem\.' lib test)

- **Stores.** Everything that took a FACT database id still does; it now goes
  through `Datumo.Store`, with `Datumo.Store.Fact` serving it. `Datumo.Reader`
  is a thin facade over the store and `Datumo.Query.selects?/2`.

### Added

- `Datumo.Store`, the (unstable) behaviour behind every read and append, and
  `Datumo.Store.Memory`, a store in memory with the same contract, for tests.

### Not yet

- Subscriptions. An automation that pushes with `Fact.subscribe/3` still
  builds its query with `Fact.QueryItem`; `Datumo.Store` will get `subscribe`
  when it moves over.

### Fixed

- `selects?/2` with several values for one data key
  (`data(color: ["red", "blue"])`) never matched; it now matches any of them,
  as FACT does.
- A data query no longer fails with `{:error, :invalid_indexer_module}` the
  first time in a VM (a FACT issue: the indexer module wasn't loaded before
  `function_exported?/3`).

## 0.1.0 (2026-11-30)

The framework of the Elixir FACT build kit, as a library: `Decide`,
`StateChange`, `StateView`, `Event`, `Command`, `Reader`, `Scenario`.
