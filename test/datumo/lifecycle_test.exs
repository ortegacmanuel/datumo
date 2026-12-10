defmodule Datumo.LifecycleTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Plug.Test
  import Plug.Conn

  alias Datumo.LifecycleTest.Model, as: M
  alias Datumo.Model
  alias Datumo.Model.Lifecycle

  defp model, do: M.__datumo_model__()

  defp compile(body) do
    name = "Datumo.LifecycleTest.M#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{name} do
      use Datumo.Model, name: "Test"
      alias Datumo.Lending
      alias Datumo.LifecycleTest
      #{body}
    end
    """)
  end

  defp problems(body) do
    assert_raise(CompileError, fn -> compile(body) end).description
  end

  describe "the model" do
    test "slices/1 leaves tombstones out; tombstones/1 and all_slices/1 have them" do
      live = for {_, s} <- Model.slices(model()), do: s.name
      retired = for {_, s} <- Model.tombstones(model()), do: s.name

      assert live == ["Borrow book", "Shelf's books", "Old reservations"]
      assert retired == ["Reserve book", "Reservations", "Remind reservations"]
      assert length(Model.all_slices(model())) == 6
    end

    test "a slice's status and dates" do
      {_, borrow} = Enum.find(Model.slices(model()), fn {_, s} -> s.name == "Borrow book" end)

      assert {borrow.status, borrow.since, borrow.sunset} ==
               {:deprecated, ~D[2026-12-01], ~D[2027-03-01]}

      {_, reserve} =
        Enum.find(Model.tombstones(model()), fn {_, s} -> s.name == "Reserve book" end)

      assert reserve.status == :retired
      assert [%{name: "BookReserved"}] = reserve.produces
    end

    test "status and dates go through JSON and back" do
      map = Model.to_map(model())
      [chapter] = map["chapters"]
      borrow = Enum.find(chapter["slices"], &(&1["name"] == "Borrow book"))

      assert {borrow["status"], borrow["since"], borrow["sunset"]} ==
               {"deprecated", "2026-12-01", "2027-03-01"}

      back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
      assert Model.tombstones(back) |> length() == 3
      assert Model.to_map(back) == map
    end

    test "a retired slice keeps only what it produces" do
      message =
        problems("""
        chapter "C" do
          state_change "Lend" do
            status :retired
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end
        end
        retired Lending.BookLent, because: :dropped
        """)

      assert message =~ "C / Lend: a retired slice keeps only what it `produces`, not `command`"
      assert message =~ "not `decider`"
    end

    test "a retired name isn't reused" do
      message =
        problems("""
        chapter "C" do
          state_view "Loans" do
            status :retired
          end
        end
        chapter "D" do
          state_view "Loans" do
            read_model Lending.Loans
            reads [Lending.BookLent]
          end
        end
        produced_elsewhere [Lending.BookLent]
        """)

      assert message =~ ~s(slice "Loans" is retired in chapter "C"; a retired name isn't reused)
    end

    test "an event only a retired slice produces is declared retired" do
      message =
        problems("""
        chapter "C" do
          state_change "Reserve" do
            status :retired
            produces LifecycleTest.BookReserved
          end
        end
        """)

      assert message =~
               ~s(C / Reserve: BookReserved is produced only by this retired slice; declare it `retired "BookReserved", because: …`)
    end

    test "an event a live slice still produces needs no retired entry" do
      assert [{_, _}] =
               compile("""
               chapter "C" do
                 state_change "Lend, the old way" do
                   status :retired
                   produces Lending.BookLent
                 end
                 state_change "Lend" do
                   command Lending.LendBook
                   decider Lending.Decider
                   produces Lending.BookLent
                 end
               end
               """)
    end

    test "status values and dates are checked" do
      message =
        problems("""
        chapter "C" do
          state_view "Gone" do
            status :gone, since: "yesterday"
          end
          state_view "Past" do
            status :retired, sunset: ~D[2027-01-01]
          end
        end
        """)

      assert message =~ "`status` is one of [:deprecated, :retired], not :gone"
      assert message =~ ~s|`status` `since:` is a date (~D[…]), not "yesterday"|
      assert message =~ "a retired slice has no `sunset:`"
    end
  end

  describe "the reference" do
    test "tombstones aren't compared; a retired name still in the reference says so" do
      reference = %Model{
        name: "Ref",
        chapters: [
          %Model.Chapter{
            name: "Lending",
            slices:
              Enum.map(Model.slices(model()), &elem(&1, 1)) ++
                [%Model.Slice{name: "Reserve book", type: :state_change}]
          }
        ]
      }

      assert Model.diff(model(), reference) == [
               {"Reserve book",
                "Reserve book: retired in the model, still to be built in the reference"}
             ]
    end
  end

  describe "the entry point and the transports" do
    setup do
      {:ok, store} = Datumo.Store.Memory.start_link()
      Process.put(:entry_store, store)
      :ok
    end

    test "a retired slice is gone, not unknown" do
      assert M.execute("Reserve book", %{}, %{member_id: "m1"}) == {:error, :retired_slice}
      assert M.read("Reservations", %{}, nil) == {:error, :retired_slice}
      assert M.read("Nothing", %{}, nil) == {:error, :unknown_slice}
    end

    test "a deprecated slice runs, and says so in the log once" do
      :persistent_term.erase({Datumo.Entry, :deprecated, "Shelf's books"})
      log = capture_log(fn -> assert M.read("Shelf's books", 10, nil) == [] end)
      assert log =~ ~s("Shelf's books" is deprecated)
    end

    test "the web: 410 for a retired slice, the headers on a deprecated one" do
      opts = Datumo.Web.init(model: M)

      gone = conn(:get, "/views/reservations") |> Datumo.Web.call(opts)
      assert gone.status == 410
      assert Jason.decode!(gone.resp_body) == %{"error" => "retired_slice"}

      assert (conn(:get, "/views/nothing") |> Datumo.Web.call(opts)).status == 404

      borrow =
        conn(:post, "/commands/borrow-book", Jason.encode!(%{book_id: "b1"}))
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-member", "m1")
        |> Datumo.Web.call(opts)

      assert get_resp_header(borrow, "deprecation") == ["@1796083200"]
      assert get_resp_header(borrow, "sunset") == ["Mon, 01 Mar 2027 00:00:00 GMT"]

      shelf = conn(:get, "/views/shelfs-books") |> Datumo.Web.call(opts)
      assert get_resp_header(shelf, "deprecation") == ["true"]
      assert get_resp_header(shelf, "sunset") == []
    end

    test "OpenAPI marks a deprecated operation and lists no retired one" do
      spec = Datumo.Web.OpenAPI.spec(M, [])
      paths = spec["paths"]

      assert paths["/commands/borrow-book"]["post"]["deprecated"] == true

      assert paths["/commands/borrow-book"]["post"]["description"] =~
               "Deprecated (since 2026-12-01, sunset 2027-03-01)."

      refute Map.has_key?(paths["/views/old-reservations"]["get"], "deprecated")
      refute Map.has_key?(paths, "/views/reservations")
    end

    test "MCP: a deprecated tool says so; a retired one is gone" do
      assert Datumo.Transport.retired_slugs(M) == MapSet.new(["reserve-book", "reservations"])
    end
  end

  describe "processors" do
    test "a retired automation isn't one App starts, and a hand-started one is refused" do
      {_, remind} =
        Enum.find(Model.tombstones(model()), fn {_, s} -> s.name == "Remind reservations" end)

      assert Datumo.Processor.automation(model(), remind) == nil

      Process.flag(:trap_exit, true)

      automation = %{
        name: "Remind reservations",
        processor: __MODULE__.NoSuchProcessor,
        model: model()
      }

      assert Datumo.Processor.start_link(automation: automation, store: nil) ==
               {:error, {:retired_slice, "Remind reservations"}}

      assert Datumo.Processor.start_link(
               automation: Map.delete(automation, :model),
               store: nil
             ) == {:error, {:no_model, "Remind reservations"}}
    end
  end

  describe "the reports" do
    test "who still reads the retired events, and the views that read only them" do
      assert Lifecycle.readers_of_retired(model()) == %{
               "BookReserved" => ["Old reservations"],
               "BookWeeded" => []
             }

      assert Lifecycle.past_only_views(model()) == ["Old reservations"]
    end

    test "verify lists deprecated slices, past sunset or not, and never fails on them" do
      report = Datumo.Verify.run(model())
      life = Datumo.Verify.lifecycle(report, ~D[2027-04-01])

      assert [
               %{slice: "Borrow book", past_sunset: true},
               %{slice: "Shelf's books", past_sunset: false}
             ] = life.deprecated

      assert length(life.retired) == 3
      assert Datumo.Verify.to_map(report)["lifecycle"]["past_only_views"] == ["Old reservations"]
    end
  end

  describe "the retired_slices rule" do
    test "a retired slice's folder keeps only its events" do
      config = Datumo.Rules.config(app: :datumo, model: M)
      offences = Datumo.Rules.RetiredSlices.check(config)

      # BookReserved lives in test/support/lifecycle.ex: everything else in
      # that folder is what a real tombstone folder wouldn't keep.
      assert {"support",
              "test/support/entry.ex: \"Reserve book\" is retired; its folder keeps only its events"} in offences

      refute Enum.any?(offences, fn {_, m} -> m =~ "lifecycle.ex" end)
    end

    test "without a model it passes" do
      assert Datumo.Rules.RetiredSlices.check(Datumo.Rules.config(app: :datumo)) == []
    end
  end

  describe "the IDE" do
    test "draws a tombstone with only its events, greyed; marks a deprecated slice" do
      [chapter] = Datumo.IDE.Layout.chapters(model())
      reserve = Enum.find(chapter.slices, &(&1.name == "Reserve book"))
      assert reserve.status == :retired

      columns = Enum.filter(chapter.nodes, &(&1.slice == reserve.id))
      assert Enum.map(columns, & &1.kind) == [:event]

      html = model() |> Datumo.IDE.Page.render(nil, "x") |> IO.iodata_to_binary()
      assert html =~ "life-retired"
      assert html =~ ~s(<span class="life-tag">deprecated</span>)
    end
  end

  describe "the freeze check" do
    test "retired event modules are frozen with their shape; strings by name only" do
      contracts = Datumo.Freeze.contracts(model())

      assert contracts["BookReserved"] == %{
               fields: ["book_id", "member_id"],
               tags: %{"book" => ["book_id"]}
             }

      assert contracts["BookWeeded"] == %{fields: nil, tags: nil}
    end
  end
end
