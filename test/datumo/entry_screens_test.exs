defmodule Datumo.EntryScreensTest do
  use ExUnit.Case, async: true

  alias Datumo.EntryTest.Model
  alias Datumo.Lending.BookAdded

  @ana %{member_id: "ana"}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)

    for book <- ["b1", "b2", "b3"] do
      {:ok, _} =
        Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
    end

    {:ok, store: store}
  end

  describe "can?/2" do
    test "the entry point's own check, without running anything" do
      assert Model.can?("Borrow book", @ana)
      refute Model.can?("Borrow book", %{})
      refute Model.can?("Borrow book", nil)
      assert Model.can?("Shelf's books", nil)
      assert Model.can?("Borrow book, undeclared", :system)
      refute Model.can?("Borrow book, undeclared", @ana)
      refute Model.can?("No such slice", :system)
    end

    test "the transports ask the same" do
      {_, slice} =
        Enum.find(
          Datumo.Model.slices(Model.__datumo_model__()),
          &(elem(&1, 1).name == "Borrow book")
        )

      assert Datumo.Transport.allowed?(Datumo.EntryTest.Identity, slice, @ana)
      refute Datumo.Transport.allowed?(Datumo.EntryTest.Identity, slice, nil)
    end
  end

  describe "validate/2" do
    test "a form's errors, without the generated fields' or any id minted" do
      assert {:ok, cs} = Model.validate("Borrow book", %{"loan_id" => "forged"})
      assert cs.action == :validate
      refute cs.valid?
      assert Keyword.keys(cs.errors) == [:book_id]
      assert Ecto.Changeset.get_field(cs, :loan_id) == nil

      assert {:ok, %{valid?: true}} = Model.validate("Borrow book", %{"book_id" => "b1"})
      assert Model.validate("My loans", %{}) == {:error, :unknown_slice}
    end
  end

  describe "watch/2" do
    test "the caller hears once a burst of events the view reads is appended" do
      assert :ok = Model.watch("My loans", @ana)
      assert {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b1"}, @ana)
      assert {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b2"}, @ana)

      assert_receive {:datumo_view_changed, "My loans"}, 1_000
      refute_receive {:datumo_view_changed, _}, 200

      assert {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b3"}, @ana)
      assert_receive {:datumo_view_changed, "My loans"}, 1_000
    end

    test "only what the view reads; and its access first" do
      assert :ok = Model.watch("Shelf's books", nil)
      assert {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b1"}, @ana)
      refute_receive {:datumo_view_changed, _}, 200

      assert Model.watch("My loans", %{}) == {:error, :forbidden}
      assert Model.watch("Borrow book", @ana) == {:error, :unknown_slice}
    end
  end

  describe "a changeset's errors in the model's words" do
    defmodule Worded do
      use Datumo.Model, name: "Worded"

      produced_elsewhere [Datumo.Lending.BookAdded]

      vocabulary do
        message(:required, "Falta este dato.")
        message(:length, "Al menos %{count} letras.")
      end

      chapter "Lending" do
        state_change "Borrow book" do
          command Datumo.EntryTest.Borrow
          decider Datumo.EntryTest.Decider
          produces Datumo.Lending.BookLent
        end
      end
    end

    test "the vocabulary's words for a validation, its bindings filled in; Ecto's otherwise" do
      cs =
        Datumo.EntryTest.Borrow.changeset(%{"loan_id" => "x", "member_id" => "ab"}, %{})
        |> Ecto.Changeset.validate_length(:member_id, min: 3)
        |> Ecto.Changeset.validate_format(:loan_id, ~r/^l/)

      assert Datumo.Vocabulary.errors(Worded, "Borrow book", cs) == %{
               book_id: ["Falta este dato."],
               member_id: ["Al menos 3 letras."],
               loan_id: ["has invalid format"]
             }
    end
  end

  describe "the :slice_titles rule" do
    setup do
      root = Path.join(System.tmp_dir!(), "datumo_titles_#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(root, "lib/app_web"))
      on_exit(fn -> File.rm_rf!(root) end)
      {:ok, root: root}
    end

    test "every literal title the code calls is a live slice of the right kind", %{root: root} do
      File.write!(Path.join(root, "lib/app_web/screen.ex"), """
      defmodule AppWeb.Screen do
        def a(actor), do: App.Model.execute("Borrow book", %{}, actor)
        def b(actor), do: App.Model.read("My loans", nil, actor)
        def c(actor), do: App.Model.read(
          "Borow book", nil, actor)
        def d(actor), do: App.Model.execute("My loans", %{}, actor)
        def e(actor), do: App.Model.can?("My loans", actor)
        def f(title, actor), do: App.Model.read(title, nil, actor)
        def g(actor), do: App.Model.read("Loan \#{1}", nil, actor)
      end
      """)

      offences =
        Datumo.Rules.SliceTitles.check(%Datumo.Rules{app: :app, model: Model, root: root})

      assert Enum.map(offences, &elem(&1, 1)) == [
               ~s|lib/app_web/screen.ex:4: Model.read("Borow book"): the model has no such slice|,
               ~s|lib/app_web/screen.ex:6: Model.execute("My loans"): it's a state view; `execute` takes a state change|
             ]

      assert [{"lib/app_web/screen.ex", _} | _] = offences
    end
  end
end
