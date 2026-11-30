defmodule Datumo.RulesTest do
  use ExUnit.Case, async: true

  alias Datumo.Rules

  # A small app on disk that holds every rule; each test adds one breach. Its
  # namespace is the test events' (`Datumo.Lending`), so `:event_spec` finds them.
  setup do
    root = Path.join(System.tmp_dir!(), "datumo_rules_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)

    write(root, "lib/shop/slices/lend_book/decider.ex", """
    defmodule Datumo.Lending.Slices.LendBook.Decider do
      def query(cmd), do: Datumo.Lending.Slices.LendBook.Query.of(cmd)
      def initial_state, do: nil
      def apply_event(state, _event), do: state
      def execute(_state, _cmd), do: {:ok, []}
    end
    """)

    write(root, "lib/shop/slices/lend_book/context.ex", """
    defmodule Datumo.Lending.Slices.LendBook.Context do
      def execute(params), do: params
    end
    """)

    write(root, "lib/shop/slices/books_to_return/read_model.ex", """
    defmodule Datumo.Lending.Slices.BooksToReturn.ReadModel do
      def query, do: :all
    end
    """)

    write(root, "lib/shop/slices/books_to_return/context.ex", """
    defmodule Datumo.Lending.Slices.BooksToReturn.Context do
      def pending, do: []
    end
    """)

    write(root, "lib/shop/slices/remind/processor.ex", """
    defmodule Datumo.Lending.Slices.Remind.Processor do
      alias Datumo.Lending.Slices.BooksToReturn.Context, as: Queue
      alias Datumo.Lending.Catalogue
      def run, do: {Queue.pending(), Catalogue.all(), Datumo.Lending.Application}
    end
    """)

    write(root, "lib/shop/catalogue.ex", """
    defmodule Datumo.Lending.Catalogue do
      def all, do: []
    end
    """)

    write(root, ".build-kit/.slices/lending/lend_book/slice.json", %{
      "title" => "Lend book",
      "specifications" => [%{"title" => "lends a book"}],
      "events" => [
        %{"title" => "BookAdded", "fields" => [%{"name" => "bookId", "idAttribute" => true}]},
        %{
          "title" => "BookLent",
          "fields" => [
            %{"name" => "bookId", "idAttribute" => true},
            %{"name" => "memberId", "tag" => true},
            %{"name" => "loanId"}
          ]
        }
      ]
    })

    write(root, ".build-kit/.slices/lending/summary/slice.json", %{"title" => "Summary"})

    write(root, "test/shop/slices/lend_book/decider_test.exs", """
    defmodule Datumo.Lending.Slices.LendBook.DeciderTest do
      use ExUnit.Case
      import Datumo.Scenario

      describe "lends a book" do
        test "it lends" do
        end
      end
    end
    """)

    config =
      Rules.config(app: :shop, namespace: "Datumo.Lending", root: root, domain: ~w(Catalogue))

    %{root: root, config: config}
  end

  defp write(root, path, content) do
    file = Path.join(root, path)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, if(is_map(content), do: Jason.encode!(content), else: content))
  end

  defp run(config, name) do
    rule = Enum.find(Rules.all(), &(&1.name() == name))
    Rules.run(rule, config)
  end

  defp breaches(config), do: for(rule <- Rules.all(), m <- Rules.run(rule, config), do: m)

  test "the fixture app holds every rule", %{config: config} do
    assert breaches(config) == []
  end

  test "slice_isolation: a slice that names another slice", %{root: root, config: config} do
    write(root, "lib/shop/slices/lend_book/helper.ex", """
    defmodule Datumo.Lending.Slices.LendBook.Helper do
      alias Datumo.Lending.Slices.BooksToReturn.{ReadModel}
      def x, do: {ReadModel, Datumo.Lending.Slices.Remind.Context, Datumo.Lending.Pricing}
    end
    """)

    assert run(config, :slice_isolation) == [
             "lib/shop/slices/lend_book/helper.ex: names Datumo.Lending.Slices.BooksToReturn.ReadModel",
             "lib/shop/slices/lend_book/helper.ex: names Datumo.Lending.Slices.Remind.Context",
             "lib/shop/slices/lend_book/helper.ex: names Datumo.Lending.Pricing"
           ]
  end

  test "domain_purity: a domain module that folds, reads the store or the clock",
       %{root: root, config: config} do
    write(root, "lib/shop/catalogue.ex", """
    defmodule Datumo.Lending.Catalogue do
      def all(db), do: db |> Datumo.Store.read(:all) |> Enum.map(& &1["event_type"])
      def today, do: Date.utc_today()
    end
    """)

    assert run(config, :domain_purity) == [
             "lib/shop/catalogue.ex: reads the store",
             "lib/shop/catalogue.ex: folds events",
             "lib/shop/catalogue.ex: reads the clock"
           ]

    assert run(%{config | domain: ~w(Catalogue Pricing)}, :domain_purity) |> List.last() ==
             "lib/shop/pricing.ex: declared in :domain, but there is no such file"
  end

  test "slice_contract: a function outside the contract", %{root: root, config: config} do
    write(root, "lib/shop/slices/books_to_return/read_model.ex", """
    defmodule Datumo.Lending.Slices.BooksToReturn.ReadModel do
      def query, do: :all
      defp overdue?(_loan), do: true
    end
    """)

    assert run(config, :slice_contract) ==
             ["lib/shop/slices/books_to_return/read_model.ex: defines overdue?"]
  end

  test "context_api: a Context without its role's function", %{root: root, config: config} do
    write(root, "lib/shop/slices/lend_book/context.ex", """
    defmodule Datumo.Lending.Slices.LendBook.Context do
      def lend(params), do: params
    end
    """)

    assert run(config, :context_api) ==
             ["lib/shop/slices/lend_book/context.ex: a write slice exposes execute/1"]

    assert run(%{config | queue_function: :todo}, :context_api) |> List.first() =~
             "books_to_return/context.ex: a read slice exposes read/0 or read/1 (a TODO queue, todo/0)"
  end

  test "automation_queue: a compiled queue without its function", %{root: root, config: config} do
    # The rule checks compiled modules. The fixture's queue isn't compiled, as
    # when the automation is built before its queue: nothing to check yet.
    assert run(config, :automation_queue) == []

    write(root, "lib/shop/slices/remind/processor.ex", """
    defmodule Datumo.Lending.Slices.Remind.Processor do
      alias Datumo.Lending.Slices.Queued.Context, as: Queue
    end
    """)

    defmodule Elixir.Datumo.Lending.Slices.Queued.Context do
      def other, do: nil
    end

    assert run(config, :automation_queue) == [
             "lib/shop/slices/remind/processor.ex: Datumo.Lending.Slices.Queued.Context.pending/0 is missing"
           ]
  end

  test "no_persistence: a Repo, a persisted schema, a migration", %{root: root, config: config} do
    write(root, "lib/shop/repo.ex", "use Ecto.Repo\n")
    write(root, "lib/shop/book.ex", "  schema \"books\" do\n")

    assert run(config, :no_persistence) == [
             "lib/shop/book.ex: a persisted schema (`schema \"...\"`); use `embedded_schema`",
             "lib/shop/repo.ex: an Ecto.Repo"
           ]
  end

  test "event_spec: tags that differ from the board, a type not on it",
       %{root: root, config: config} do
    write(root, ".build-kit/.slices/lending/lend_book/slice.json", %{
      "title" => "Lend book",
      "specifications" => [%{"title" => "lends a book"}],
      "events" => [%{"title" => "BookAdded", "fields" => []}]
    })

    assert run(config, :event_spec) == [
             "BookAdded: tags [\"book\"], the board says []",
             "BookLent: not on the board (renamed or invented)"
           ]

    File.rm_rf!(Path.join(root, ".build-kit"))
    assert run(config, :event_spec) == []
  end

  test "board_scenarios: tests that aren't the board's scenarios", %{root: root, config: config} do
    write(root, "test/shop/slices/lend_book/decider_test.exs", """
    defmodule T do
      import Datumo.Scenario

      describe "lends a book twice" do
      end

      test "loose" do
      end
    end
    """)

    write(root, "test/shop/slices/lend_book/other_test.exs", "")
    write(root, "test/shop/slices/lend_book/extra_test.exs", "@moduletag :extra\n")

    assert run(config, :board_scenarios) == [
             "test/shop/slices/lend_book: other_test.exs is not a scenario test",
             "test/shop/slices/lend_book: describe not on the board: lends a book twice",
             "test/shop/slices/lend_book: scenario without its describe: lends a book",
             "test/shop/slices/lend_book: 1 test(s) outside a describe"
           ]
  end

  test "scenario_shape: helpers, direct calls, no Datumo.Scenario", %{root: root, config: config} do
    write(root, "test/shop/slices/lend_book/decider_test.exs", """
    defmodule T do
      describe "lends a book" do
        test "it lends", do: Decider.execute(state(), %{})
      end

      defp state, do: nil
    end
    """)

    assert run(config, :scenario_shape) == [
             "test/shop/slices/lend_book/decider_test.exs: helper function state",
             "test/shop/slices/lend_book/decider_test.exs: calls Decider.execute directly; use decide/3 or read/3",
             "test/shop/slices/lend_book/decider_test.exs: doesn't import Datumo.Scenario"
           ]
  end

  test "pending: a breach in the list is let through; an entry that complies breaks the rule",
       %{root: root, config: config} do
    write(root, "lib/shop/slices/books_to_return/read_model.ex", """
    defmodule Datumo.Lending.Slices.BooksToReturn.ReadModel do
      defp overdue?(_loan), do: true
    end
    """)

    config = %{config | pending: [slice_contract: ~w(books_to_return lend_book)]}

    assert run(config, :slice_contract) ==
             ["lend_book: pending for :slice_contract, but it complies; take it out"]
  end

  test "config: options override the app's config; typos raise" do
    Application.put_env(:datumo_rules_test, Datumo.Rules, domain: ~w(A), off: [:context_api])

    config = Rules.config(app: :datumo_rules_test, domain: ~w(B))
    assert config.domain == ~w(B)
    assert config.namespace == "DatumoRulesTest"
    refute Datumo.Rules.ContextApi in Rules.enabled(config)

    assert_raise ArgumentError, ~r/unknown Datumo rule :slice_isolaton/, fn ->
      Rules.config(app: :datumo_rules_test, off: [:slice_isolaton])
    end

    assert_raise ArgumentError, ~r/unknown Datumo.Rules option/, fn ->
      Rules.config(app: :datumo_rules_test, pendng: [])
    end
  end
end
