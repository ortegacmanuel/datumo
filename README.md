# Datumo

An opinionated event-sourcing framework for Elixir apps built from
[Event Modeling](https://eventmodeling.org) slices, on the
[FACT](https://github.com/evntd/fact) event store.

> **Early.** Datumo is being extracted from two real apps. Until 1.0 the API
> can change between minor versions; every change that touches your slices is
> in the changelog.

*Datumo* is Esperanto for "a datum": one piece of data, one fact.

## What it is

Each slice of the board becomes a small module that Datumo runs:

- **Write slices** implement `Datumo.StateChange`: `query/1` names the past
  events the decision needs, `apply_event/2` folds them, `execute/2` decides.
  `Datumo.Decide` reads, folds, decides and appends with a
  [DCB](https://dcb.events) append condition: the append fails if anything the
  decision read changed in between, and the decision is retried.
- **Read slices** implement `Datumo.StateView`: the view is folded when it's
  read, from the events its query names. No tables to keep in sync.
- **Events** are structs that say their board type and tags:
  `@derive {Datumo.Event, type: "BookLent", tags: [:book_id, :member_id]}`.
- **Commands** are `embedded_schema`s (`use Datumo.Command`): `new/2` checks
  their shape with an Ecto changeset before anything is decided.
- **Tests are the board's scenarios**: `Datumo.Scenario` runs
  `given |> decide |> expect` through the slice's own query, so a query that
  misses an event fails the test instead of passing silently.
- **Architecture rules** keep it that way: `Datumo.Rules` checks that a slice
  names no other slice, that its decider defines only the contract, that its
  tests are the board's scenarios, that events match the board, and more.

The opinions are deliberate: one store (FACT), DCB instead of aggregates,
folding on read, Ecto changesets for input. No database server.

Slices never name the store: they query with `Datumo.Query`, and every read
and append goes through `Datumo.Store`. FACT is the store Datumo supports;
the behaviour exists so another one can be added if FACT ever reaches a
limit, and `Datumo.Store.Memory` keeps it honest in tests.

## Installation

In a Phoenix app (`mix phx.new my_app --no-ecto`):

```sh
mix igniter.install datumo
```

That adds the dependency and the thin layer an app keeps: FACT and a
`TaskSupervisor` in the supervision tree, `fact_db/0`, the store's path per
environment, `datumo.setup` and `datumo.reset` in the aliases, and the
architecture rules (`config` and one test file). It changes nothing that's
already there, so it can run again. Without
[Igniter](https://hexdocs.pm/igniter), add `{:datumo, "~> 0.6"}` and see
`mix help datumo.install` for what to set up by hand.

## A write slice

```elixir
defmodule Library.Slices.LendBook.Decider do
  use Datumo.StateChange

  alias Library.Slices.LendBook.{BookLent, LendBook}

  @impl true
  def query(%LendBook{book_id: book_id}) do
    Datumo.Query.types(["BookAdded", "BookLent"])
    |> Datumo.Query.tags(["book:#{book_id}"])
  end

  @impl true
  def initial_state, do: %{added: false, lent: false}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded"}), do: %{state | added: true}
  def apply_event(state, %{"event_type" => "BookLent"}), do: %{state | lent: true}

  @impl true
  def execute(%LendBook{} = cmd, state) do
    cond do
      not state.added -> {:error, :book_not_found}
      state.lent -> {:error, :book_already_lent}
      true -> {:ok, [%BookLent{loan_id: cmd.loan_id, book_id: cmd.book_id, member_id: cmd.member_id}]}
    end
  end
end

Datumo.Decide.execute(db, Library.Slices.LendBook.Decider, cmd)
```

## The model

The app's event model is declared in code, in the board's words, and checked
when it compiles:

```elixir
defmodule MyApp.Model do
  use Datumo.Model, name: "Lending library"

  alias MyApp.Slices.{Catalogue, LendBook}

  chapter "Lending library" do
    state_change "Lend book" do
      command LendBook.LendBook
      decider LendBook.Decider
      produces LendBook.BookLent
    end

    state_view "Catalogue" do
      read_model Catalogue.ReadModel
      reads [LendBook.BookLent]
    end
  end
end
```

A decider that isn't a `Datumo.StateChange`, an event a view reads that no
slice produces, an automation whose to-do list isn't a view of the model:
each is a `CompileError` naming its chapter and slice. With
`config :my_app, Datumo.Rules, model: MyApp.Model`, `mix datumo.validate`
compares the model with the board's `slice.json` files, and so does the
`:board_model` rule in `mix test`. `mix datumo.model` prints it as JSON.

The model isn't written by hand: `mix datumo.gen.model` writes it from the
board. For each slice the board has as built it finds the slice's modules by
the build kit's conventions (the folder is the slice's title, the decider is
`…Decider`, an event is the struct whose type is the board's title), keeps
the slices that pass the model's checks, and lists the rest with why: a
slice renamed on one side only, a module off the conventions. Those go in the
`:board_model` rule's `pending` list until they're fixed.

## The rules

One test file runs them all:

```elixir
defmodule MyApp.RulesTest do
  use Datumo.Rules.Test, app: :my_app
end
```

What doesn't comply yet goes in `config`, per rule, and the list only shrinks:
an entry that already complies breaks its rule until it's taken out.

```elixir
config :my_app, Datumo.Rules,
  domain: ~w(Catalogue),
  pending: [slice_contract: ~w(lend_book)],
  off: [:context_api]
```

The ten rules and their options are in `Datumo.Rules`.

A full app built this way:
[eventmodelers-elixir-fact-library](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-library),
a lending library. It is built by the
[Elixir FACT build kit](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-kit)
for [eventmodelers.ai](https://eventmodelers.ai).

## License

MIT
