defmodule Datumo.GenChangeTest do
  # Compiles generated apps into the VM: not async, modules are redefined.
  use ExUnit.Case, async: false

  alias Datumo.Gen
  alias Datumo.Gen.{Change, Status}
  alias Datumo.Model

  @format [locals_without_parens: Datumo.Model.locals_without_parens() ++ [field: 2]]

  setup do
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, false) end)

    n = System.unique_integer([:positive])
    root = Path.join(System.tmp_dir!(), "datumo_gen_change_#{n}")
    File.rm_rf!(root)
    on_exit(fn -> File.rm_rf!(root) end)

    namespace = "ChangeApp#{n}"
    app = "change_app#{n}"
    model_file = Path.join(root, "lib/#{app}/model.ex")
    File.mkdir_p!(Path.dirname(model_file))

    File.write!(model_file, """
    defmodule #{namespace}.Model do
      use Datumo.Model, name: "Change"

      alias #{namespace}.Slices

      # Lending, as the board has it.
      chapter "Lending" do
      end
    end
    """)

    ctx = %{
      root: root,
      app: app,
      namespace: namespace,
      model_file: model_file,
      frozen: MapSet.new(),
      lwp: []
    }

    {:ok, command} = Gen.parse_element("LendBook loan_id:string book_id:string")
    {:ok, lent} = Gen.parse_element("BookLent loan_id:string book_id:string:tag")
    opts = [app: app, namespace: namespace, chapter: "Lending"]
    generate(ctx, Gen.state_change("Lend book", opts ++ [command: command, events: [lent]]))

    model = compile(ctx)
    [lent] = slice!(model, "Lend book").produces

    generate(
      ctx,
      Gen.state_view("Loans",
        app: app,
        namespace: namespace,
        chapter: "Lending",
        reads: [%{type: "BookLent", module: inspect(lent.module), fields: lent.fields}]
      )
    )

    {:ok, Map.put(ctx, :model, compile(ctx))}
  end

  defp generate(ctx, spec, form \\ :files) do
    spec = if form == :files, do: Map.put(spec, :form, :files), else: spec
    for {path, source} <- Gen.files(spec), do: write(Path.join(ctx.root, path), source)
    model = File.read!(ctx.model_file)

    {:ok, model} =
      Gen.insert(model, spec.chapter, Gen.model_entry(spec, Gen.prefix(model, ctx.namespace)))

    write(ctx.model_file, model)
  end

  defp write(file, source) do
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, IO.iodata_to_binary(Code.format_string!(source, @format)) <> "\n")
  end

  defp compile(ctx) do
    for {module, _} <- :code.all_loaded(),
        String.starts_with?(Atom.to_string(module), "Elixir.#{ctx.namespace}.") do
      :code.purge(module)
      :code.delete(module)
    end

    files = Path.wildcard(Path.join(ctx.root, "lib/**/*.ex"))

    {{:ok, _, _}, _io} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        Kernel.ParallelCompiler.compile(files, return_diagnostics: true)
      end)

    Module.concat([ctx.namespace, "Model"]).__datumo_model__()
  end

  # Applies a change, compiles, returns the new model.
  defp change!(ctx, {:ok, ops}) do
    for op <- ops do
      case op do
        {:write, path, source} -> write(path, source)
        {:delete, path} -> File.rm!(path)
      end
    end

    compile(ctx)
  end

  defp slice!(model, name) do
    {_, s} = Enum.find(Model.all_slices(model), fn {_, s} -> s.name == name end)
    s
  end

  defp squash(source), do: String.replace(source, ~r/\s+/, " ")

  defp folder(ctx, name), do: Path.join(ctx.root, "lib/#{ctx.app}/slices/#{name}")

  test "a derived slice: fields, events and personal fields are values on its lines", ctx do
    {:ok, command} = Gen.parse_element("ReturnBook loan_id:string")
    {:ok, returned} = Gen.parse_element("BookReturned loan_id:string:tag")

    spec =
      Gen.state_change("Return book",
        app: ctx.app,
        namespace: ctx.namespace,
        chapter: "Lending",
        command: command,
        events: [returned]
      )

    generate(ctx, spec, :derived)

    # A repeat that retells the step: its lines list every field.
    source = File.read!(ctx.model_file)

    write(
      ctx.model_file,
      String.replace(source, ~r/\n  end\nend\n*$/, """

          repeats "Return book", as: "Bo returns" do
            command ReturnBook, loan_id: "l2"
            event BookReturned, loan_id: "l2"
          end
        end
      end
      """)
    )

    ctx = %{ctx | model: compile(ctx)}
    refute File.exists?(Path.join(folder(ctx, "return_book"), "return_book.ex"))

    model = change!(ctx, Change.add_fields(ctx, "ReturnBook", [returned_on: :date], []))
    source = squash(File.read!(ctx.model_file))
    assert source =~ ~s|command ReturnBook, loan_id: "loan_id-1", returned_on: ~D[2026-01-01]|
    assert source =~ ~s|command ReturnBook, loan_id: "l2", returned_on: ~D[2026-01-01]|
    assert slice!(model, "Return book").command.fields == [loan_id: :string, returned_on: :date]

    ctx = %{ctx | model: model}
    {:ok, fee} = Gen.parse_element("LateFeeCharged loan_id:string:tag fee:integer")
    model = change!(ctx, Change.add_event(ctx, "Return book", fee))
    source = squash(File.read!(ctx.model_file))
    assert source =~ ~s|event LateFeeCharged, loan_id: tag("loan_id-1"), fee: 1|
    assert source =~ ~s|event LateFeeCharged, loan_id: "loan_id-1", fee: 1|

    assert ["BookReturned", "LateFeeCharged"] =
             Enum.map(slice!(model, "Return book").produces, & &1.name)

    ctx = %{ctx | model: model}
    model = change!(ctx, Change.add_fields(ctx, "BookReturned", [email: :string], []))
    ctx = %{ctx | model: model}

    model =
      change!(
        ctx,
        Change.set_personal(ctx, "BookReturned", :email, [subject: :loan_id, purpose: :account],
          erase: :on_request
        )
      )

    assert squash(File.read!(ctx.model_file)) =~
             ~s|email: personal("email-1", subject: :loan_id, purpose: :account)|

    [returned | _] = slice!(model, "Return book").produces
    assert [{:email, %{subject: :loan_id, purpose: :account}}] = returned.personal
    assert returned.module.__struct__() |> Map.has_key?(:email)
  end

  describe "since 0.7.95" do
    defp return_book(ctx, scenarios \\ "") do
      {:ok, command} = Gen.parse_element("ReturnBook loan_id:string")
      {:ok, returned} = Gen.parse_element("BookReturned loan_id:string:tag")

      spec =
        Gen.state_change("Return book",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Lending",
          command: command,
          events: [returned]
        )

      generate(ctx, spec, :derived)

      if scenarios != "" do
        source = File.read!(ctx.model_file)

        write(
          ctx.model_file,
          String.replace(source, ~s|event BookReturned, loan_id: tag("loan_id-1")|, """
          event BookReturned, loan_id: tag("loan_id-1")

          #{scenarios}
          """)
        )
      end

      File.write!(Path.join(folder(ctx, "return_book"), "decider.ex"), """
      defmodule #{ctx.namespace}.Slices.ReturnBook.Decider do
        use Datumo.StateChange
        alias #{ctx.namespace}.Slices.ReturnBook.{BookReturned, ReturnBook}
        @impl true
        def query(_cmd), do: :none
        @impl true
        def initial_state, do: nil
        @impl true
        def apply_event(state, _event), do: state
        @impl true
        def execute(%ReturnBook{loan_id: id}, _), do: {:ok, [%BookReturned{loan_id: id}]}
      end
      """)
    end

    defp append_to_chapter(ctx, text) do
      source = File.read!(ctx.model_file)

      write(
        ctx.model_file,
        String.replace(source, ~r/\n  end\nend\n*$/, "\n" <> text <> "\n  end\nend\n")
      )
    end

    test "split_reads: each read goes to the view's first step after its producer", ctx do
      return_book(ctx)
      append_to_chapter(ctx, ~s|repeats "Loans", as: "Loans again"|)

      source = File.read!(ctx.model_file)

      write(
        ctx.model_file,
        String.replace(
          source,
          "reads [Slices.LendBook.BookLent]",
          "reads [Slices.LendBook.BookLent, Slices.ReturnBook.BookReturned]"
        )
      )

      ctx = %{ctx | model: compile(ctx)}

      assert {:ok,
              %{own: ["BookLent"], repeats: [{"Loans again", ["BookReturned"]}], pending: []}} =
               Change.reads_plan(ctx, "Loans")

      model = change!(ctx, Change.split_reads(ctx, "Loans"))
      source = squash(File.read!(ctx.model_file))
      assert source =~ "reads [Slices.LendBook.BookLent] scenarios Slices.Loans.Scenarios"

      assert source =~
               ~s|repeats "Loans", as: "Loans again" do reads [Slices.ReturnBook.BookReturned] end|

      assert slice!(model, "Loans").reads == ["BookLent", "BookReturned"]
    end

    test "reads_plan: an event produced after the view's last step is pending", ctx do
      return_book(ctx)
      source = File.read!(ctx.model_file)

      write(
        ctx.model_file,
        String.replace(
          source,
          "reads [Slices.LendBook.BookLent]",
          "reads [Slices.LendBook.BookLent, Slices.ReturnBook.BookReturned]"
        )
      )

      ctx = %{ctx | model: compile(ctx)}

      assert {:ok, %{own: ["BookLent", "BookReturned"], repeats: [], pending: ["BookReturned"]}} =
               Change.reads_plan(ctx, "Loans")
    end

    test "Covered: a scenario that says what the story says", ctx do
      return_book(ctx, """
      scenarios do
        scenario "A book comes back" do
          given []
          decide %ReturnBook{loan_id: "loan_id-1"}
          expect {:ok, [%BookReturned{loan_id: "loan_id-1"}]}
        end

        scenario "Another loan" do
          given []
          decide %ReturnBook{loan_id: "l9"}
          expect {:ok, [%BookReturned{loan_id: "l9"}]}
        end
      end
      """)

      model = compile(ctx)

      assert [%{slice: "Return book", scenario: "A book comes back", inline?: true}] =
               Datumo.Gen.Covered.find(model)

      {:ok, source} =
        Datumo.Gen.Edit.remove_scenarios(File.read!(ctx.model_file), "Return book", [
          "A book comes back"
        ])

      refute source =~ "A book comes back"
      assert source =~ "Another loan"
    end

    test "eject: the derived source in a file, the line own(…), and it compiles", ctx do
      return_book(ctx)
      model = compile(ctx)
      slice = slice!(model, "Return book")
      source = Datumo.Model.Derive.element_source(slice, slice.command, :command)
      assert source =~ "use Datumo.Command"
      assert source =~ "field :loan_id, :string"

      write(Path.join(folder(ctx, "return_book"), "return_book.ex"), source)

      {:ok, model_source} =
        Datumo.Gen.Edit.own_line(
          File.read!(ctx.model_file),
          "Return book",
          :command,
          "ReturnBook"
        )

      assert model_source =~ ~s|command own(ReturnBook), loan_id: "loan_id-1"|
      write(ctx.model_file, model_source)

      assert slice!(compile(ctx), "Return book").command.origin == :own
    end
  end

  test "a first alias goes after the last use, below the moduledoc" do
    source = """
    defmodule Shelf.Model do
      @moduledoc "The model."
      use Datumo.Model, name: "Shelf"
    end
    """

    assert {:ok, edited} = Datumo.Gen.Edit.add_aliases(source, Shelf.Model, ["Shelf.Slices"])

    assert edited == """
           defmodule Shelf.Model do
             @moduledoc "The model."
             use Datumo.Model, name: "Shelf"
             alias Shelf.Slices
           end
           """
  end

  test "a pack line goes after the last alias, below the moduledoc and the use" do
    source = """
    defmodule Shelf.Model do
      @moduledoc "The model."
      use Datumo.Model, name: "Shelf"

      alias Shelf.Slices

      vocabulary do
        message :nope, "No."
      end
    end
    """

    assert {:ok, edited} =
             Datumo.Gen.Edit.add_pack(source, Datumo.Auth, "pack Datumo.Auth, version: 1")

    assert edited =~ ~r/alias Shelf.Slices\n\s*pack Datumo.Auth, version: 1\n/
    assert edited =~ ~r/@moduledoc "The model."\n\s*use Datumo.Model/
  end

  test "an event: in the model and its module; the decider isn't touched", ctx do
    decider = File.read!(Path.join(folder(ctx, "lend_book"), "decider.ex"))
    {:ok, refused} = Gen.parse_element("LoanRefused book_id:string:tag reason:string")
    model = change!(ctx, Change.add_event(ctx, "Lend book", refused))

    assert [
             %{name: "BookLent"},
             %{name: "LoanRefused", fields: [book_id: :string, reason: :string]}
           ] =
             slice!(model, "Lend book").produces

    assert File.read!(Path.join(folder(ctx, "lend_book"), "loan_refused.ex")) =~
             ~s|@derive {Datumo.Event, type: "LoanRefused", tags: [:book_id]}|

    assert File.read!(Path.join(folder(ctx, "lend_book"), "decider.ex")) == decider
    assert File.read!(ctx.model_file) =~ "# Lending, as the board has it."
    assert Status.shape(slice!(model, "Lend book")) == []

    assert {:error, ["the event type LoanRefused exists in the model"]} =
             Change.add_event(%{ctx | model: model}, "Lend book", refused)

    assert {:error, ["Loans is a state view: it has no command to produce events"]} =
             Change.add_event(%{ctx | model: model}, "Loans", refused)
  end

  test "fields: a command's schema, an event's struct and tags", ctx do
    model = change!(ctx, Change.add_fields(ctx, "LendBook", [due_on: :date], []))

    assert slice!(model, "Lend book").command.fields == [
             loan_id: :string,
             book_id: :string,
             due_on: :date
           ]

    ctx = %{ctx | model: model}
    model = change!(ctx, Change.add_fields(ctx, "BookLent", [member_id: :string], [:member_id]))
    [lent] = slice!(model, "Lend book").produces
    assert lent.fields == [loan_id: :string, book_id: :string, member_id: :string]
    assert lent.tags == ["book", "member"]
    assert Status.shape(slice!(model, "Lend book")) == []

    ctx = %{ctx | model: model}

    assert {:error, ["LendBook has due_on already" <> _]} =
             Change.add_fields(ctx, "LendBook", [due_on: :date], [])
             |> then(fn {:error, [m]} ->
               {:error, [String.replace(m, ~r/^\S+\.LendBook/, "LendBook")]}
             end)

    frozen = %{ctx | frozen: MapSet.new(["BookLent"])}
    assert {:error, [message]} = Change.add_fields(frozen, "BookLent", [note: :string], [])
    assert message =~ "BookLent is frozen (deployed)"
  end

  test "a personal field: in the model, its purpose and the event's derive", ctx do
    model = change!(ctx, Change.add_fields(ctx, "BookLent", [email: :string], []))
    ctx = %{ctx | model: model}

    assert {:error, [message]} =
             Change.set_personal(ctx, "BookLent", :email, subject: :loan_id, purpose: :account)

    assert message =~ "the purpose :account isn't declared"

    model =
      change!(
        ctx,
        Change.set_personal(
          ctx,
          "BookLent",
          :email,
          [subject: :loan_id, purpose: :account, unique: true],
          erase: :on_request
        )
      )

    [lent] = slice!(model, "Lend book").produces

    assert lent.personal == [
             email: %{subject: :loan_id, purpose: :account, forgotten: "", unique: true}
           ]

    assert [%Model.Purpose{name: :account, erase: :on_request}] = model.purposes
    assert Module.concat(Datumo.Event, lent.module).spec().personal == [:email]
    assert Status.shape(slice!(model, "Lend book")) == []

    assert File.read!(ctx.model_file) =~
             "personal: [email: [subject: :loan_id, purpose: :account, unique: true]]"

    # More fields keep the derive's personal list.
    ctx = %{ctx | model: model}
    model = change!(ctx, Change.add_fields(ctx, "BookLent", [note: :string], []))
    [lent] = slice!(model, "Lend book").produces
    assert Module.concat(Datumo.Event, lent.module).spec().personal == [:email]

    ctx = %{ctx | model: model}

    assert {:error, [message]} =
             Change.set_personal(ctx, "BookLent", :book_id, subject: :loan_id, purpose: :account)

    assert message =~ "a tag can't hold personal data"

    frozen = %{ctx | frozen: MapSet.new(["BookLent"])}

    assert {:error, [message]} =
             Change.set_personal(frozen, "BookLent", :note, subject: :loan_id, purpose: :account)

    assert message =~ "BookLent is frozen"
  end

  test "adopting: a frozen event, its tag on the field dropped from the derive", ctx do
    model = change!(ctx, Change.add_fields(ctx, "BookLent", [email: :string], []))
    ctx = %{ctx | model: model, frozen: MapSet.new(["BookLent"])}

    assert {:error, [message]} =
             Change.set_personal(
               ctx,
               "BookLent",
               :book_id,
               [subject: :loan_id, purpose: :account],
               erase: :on_request
             )

    assert message =~ "--adopt"

    model =
      change!(
        ctx,
        Change.set_personal(
          ctx,
          "BookLent",
          :book_id,
          [subject: :loan_id, purpose: :account],
          [erase: :on_request],
          adopt: true
        )
      )

    [lent] = slice!(model, "Lend book").produces
    spec = Module.concat(Datumo.Event, lent.module).spec()
    assert spec.personal == [:book_id]
    assert spec.paths == []
    refute File.read!(ctx.model_file) =~ ":book_id]"
  end

  test "adopting a retired line: a type string gets the lock's fields and tags", ctx do
    File.write!(
      ctx.model_file,
      String.replace(
        File.read!(ctx.model_file),
        ~r/\nend\n\z/,
        """

          retired "PlanApproved", because: :dropped

          personal_purposes do
            purpose :account, erase: :on_request
          end
        end
        """
      )
    )

    ctx = %{ctx | model: compile(ctx)}

    lock = %{
      "PlanApproved" => %{
        fields: ["approved_by", "approved_on", "plan_id"],
        tags: %{"plan" => ["plan_id"]},
        frozen: "2026-11-01"
      }
    }

    ctx = Map.merge(ctx, %{frozen: MapSet.new(["PlanApproved"]), lock: lock})
    opts = [subject: :plan_id, purpose: :account]

    assert {:error, [message]} =
             Change.set_personal(ctx, "PlanApproved", :approved_by, opts, nil, adopt: true)

    assert message =~ "approved_by, approved_on, plan_id: give them (--type field:type)"

    model =
      change!(
        ctx,
        Change.set_personal(ctx, "PlanApproved", :approved_by, opts, nil,
          adopt: true,
          types: %{approved_by: :string, approved_on: :date, plan_id: :string}
        )
      )

    assert [%Model.Retirement{type: "PlanApproved", tags: ["plan"]} = r] = model.retired
    assert r.fields == [approved_by: :string, approved_on: :date, plan_id: :string]
    assert Keyword.keys(r.personal) == [:approved_by]
    assert File.read!(ctx.model_file) =~ "tags: [:plan_id]"
  end

  test "a `produces` naming the event gives it up for an `event` with options" do
    source = """
    defmodule M do
      use Datumo.Model, name: "M"

      chapter "C" do
        state_change "Old" do
          status :retired, since: ~D[2026-12-01]
          produces [Slices.A.Kept, Slices.A.Gone]
        end
      end
    end
    """

    {:ok, out} =
      Datumo.Gen.Edit.put_event(source, "Old", "Gone", [fields: "[a: :string]"], [])

    assert out =~ "produces [Slices.A.Kept]"
    assert out =~ ~r/event Slices.A.Gone,\s+fields: \[a: :string\]/
  end

  test "fields the server fills: in the model, the `use` line and a generated/1 leaf", ctx do
    model =
      change!(
        ctx,
        Change.add_fields(ctx, "LendBook", [lent_at: :utc_datetime, note: :string], [], %{
          generated: [:lent_at],
          optional: [:note]
        })
      )

    slice = slice!(model, "Lend book")
    assert slice.command.generated == [:lent_at]
    assert slice.command.optional == [:note]
    assert Status.shape(slice) == []
    assert {:generated, 1} in Enum.map(Status.unwritten(slice), &{&1.function, &1.arity})

    command = File.read!(Path.join(folder(ctx, "lend_book"), "lend_book.ex"))
    assert command =~ "use Datumo.Command, generated: [:lent_at], optional: [:note]"
    assert command =~ "def generated(_actor)"

    # A second generated field: the list grows, the leaf stays one.
    ctx = %{ctx | model: model}

    model =
      change!(
        ctx,
        Change.add_fields(ctx, "LendBook", [loan_ref: :string], [], %{generated: [:loan_ref]})
      )

    assert slice!(model, "Lend book").command.generated == [:lent_at, :loan_ref]
    command = File.read!(Path.join(folder(ctx, "lend_book"), "lend_book.ex"))
    assert length(String.split(command, "def generated(")) == 2
  end

  test "marks only where they mean something", ctx do
    assert {:error, [msg]} =
             Change.add_fields(ctx, "BookLent", [at: :date], [], %{generated: [:at]})

    assert msg =~ "only a command's fields"

    assert {:error, [msg]} = Change.add_fields(ctx, "LendBook", [x: :string], [:x])
    assert msg =~ "a command has no tags"
  end

  test "a read: in the model, and a new leaf before the catch-all", ctx do
    {:ok, refused} = Gen.parse_element("LoanRefused book_id:string:tag")
    model = change!(ctx, Change.add_event(ctx, "Lend book", refused))
    ctx = %{ctx | model: model}
    model = change!(ctx, Change.add_read(ctx, "Loans", "LoanRefused"))

    assert slice!(model, "Loans").reads == ["BookLent", "LoanRefused"]
    source = File.read!(Path.join(folder(ctx, "loans"), "read_model.ex"))
    [before, _] = String.split(source, "def apply_event(state, _event)")
    assert before =~ ~s|"LoanRefused"|

    loans = slice!(model, "Loans")
    assert Enum.count(Status.unwritten(loans), &(&1.function == :apply_event)) == 1
    assert {:error, [_]} = Change.add_read(%{ctx | model: model}, "Loans", "LoanRefused")

    assert {:error, ["no slice of the model produces Nope"]} =
             Change.add_read(ctx, "Loans", "Nope")
  end

  test "a scenario: a draft with the command's example values", ctx do
    model = change!(ctx, Change.add_scenario(ctx, "Lend book", "A lent book can't be lent again"))

    assert ["Happy path", "A lent book can't be lent again"] =
             Enum.map(slice!(model, "Lend book").scenarios, & &1.name)

    assert Enum.all?(slice!(model, "Lend book").scenarios, & &1.draft)

    assert File.read!(Path.join(folder(ctx, "lend_book"), "scenarios.ex")) =~
             ~s|decide %LendBook{loan_id: "loan_id-1", book_id: "book_id-1"}|

    model =
      change!(
        %{ctx | model: model},
        Change.add_scenario(%{ctx | model: model}, "Loans", "Nothing lent")
      )

    assert Enum.map(slice!(model, "Loans").scenarios, & &1.name) == ["Happy path", "Nothing lent"]
  end

  test "deprecate: status and dates; again replaces them", ctx do
    model = change!(ctx, Change.deprecate(ctx, "Lend book", ~D[2026-12-11], ~D[2027-03-01]))
    s = slice!(model, "Lend book")
    assert {s.status, s.since, s.sunset} == {:deprecated, ~D[2026-12-11], ~D[2027-03-01]}

    model =
      change!(
        %{ctx | model: model},
        Change.deprecate(%{ctx | model: model}, "Lend book", ~D[2026-12-12], nil)
      )

    s = slice!(model, "Lend book")
    assert {s.since, s.sunset} == {~D[2026-12-12], nil}

    assert {:error, ["--sunset comes before --since"]} =
             Change.deprecate(ctx, "Loans", ~D[2027-01-01], ~D[2026-01-01])
  end

  test "people (since 0.7.105): an actor's --person, a slice's and a repeat's --by", ctx do
    model = change!(ctx, Change.put_actor(ctx, {:member, "Member", [], ["Ana", "Bo"], nil}))
    assert [%{name: :member, people: ["Ana", "Bo"]}] = model.actors
    assert File.read!(ctx.model_file) =~ ~s(actor :member, "Member", people: ["Ana", "Bo"])

    # re-declared without people: they stay
    ctx = %{ctx | model: model}
    model = change!(ctx, Change.put_actor(ctx, {:member, "Reader", [], nil}))
    assert [%{label: "Reader", people: ["Ana", "Bo"]}] = model.actors

    # a slice's by line, before its access
    {:ok, command} = Gen.parse_element("ReturnBook loan_id:string")
    {:ok, returned} = Gen.parse_element("BookReturned loan_id:string:tag")

    spec =
      Gen.state_change("Return book",
        app: ctx.app,
        namespace: ctx.namespace,
        chapter: "Lending",
        access: :member,
        by: ["Ana"],
        command: command,
        events: [returned]
      )

    assert Gen.model_entry(spec, "") =~ ~s(by "Ana"\naccess :member)

    # a repeat's by option, one person or several (the compile checks
    # them: here Loans has no access, so the text alone)
    ctx = %{ctx | model: model}

    assert {:ok, [{:write, _, source}]} =
             Change.add_repeat(ctx, "Loans", "Loans for two", "Lending", nil, ["Ana", "Bo"])

    assert source =~ ~s(repeats "Loans", as: "Loans for two", by: ["Ana", "Bo"])

    assert {:ok, [{:write, _, source}]} =
             Change.add_repeat(ctx, "Loans", "Loans for Ana", "Lending", nil, ["Ana"])

    assert source =~ ~s(repeats "Loans", as: "Loans for Ana", by: "Ana")
  end

  test "add_repeat: a step at the chapter's end or before a step; retire refuses a repeated slice",
       ctx do
    model = change!(ctx, Change.add_repeat(ctx, "Lend book", "Lend from an action", "Lending"))
    ctx = %{ctx | model: model}

    model =
      change!(
        ctx,
        Change.add_repeat(ctx, "Loans", "Loans first", "Lending", "Lend from an action")
      )

    assert for({_, s} <- Model.steps(model), do: s.name) ==
             ["Lend book", "Loans", "Loans first", "Lend from an action"]

    assert File.read!(ctx.model_file) =~ ~s(repeats "Loans", as: "Loans first")

    # since 0.7.97: right after a step
    ctx = %{ctx | model: model}

    model =
      change!(
        ctx,
        Change.add_repeat(ctx, "Loans", "Loans again", "Lending", {:after, "Lend book"})
      )

    assert for({_, s} <- Model.steps(model), do: s.name) ==
             ["Lend book", "Loans again", "Loans", "Loans first", "Lend from an action"]

    ctx = %{ctx | model: model}

    assert {:error, [taken]} = Change.add_repeat(ctx, "Loans", "Lend book", "Lending")
    assert taken =~ ~s(there's a step "Lend book" already)
    assert {:error, [_]} = Change.add_repeat(ctx, "Nope", "X", "Lending")

    assert {:error, [repeated]} = Change.retire(ctx, "Loans", ~D[2026-12-18], nil)

    assert repeated =~
             "Loans is repeated (Lending / Loans again, Lending / Loans first): remove the repeats first"
  end

  test "retire: a tombstone, its events kept and declared, its other files deleted", ctx do
    assert {:error, [message]} = Change.retire(ctx, "Lend book", ~D[2026-12-11], nil)
    assert message =~ "BookLent: no live slice will produce it"

    # The view reads BookLent: it keeps reading it, as a retired event.
    model = change!(ctx, Change.retire(ctx, "Lend book", ~D[2026-12-11], :dropped))
    s = slice!(model, "Lend book")
    assert s.status == :retired
    assert [%{name: "BookLent"}] = s.produces
    assert [%{type: "BookLent", because: :dropped}] = model.retired
    assert Enum.sort(File.ls!(folder(ctx, "lend_book"))) == ["book_lent.ex"]
    assert slice!(model, "Loans").reads == ["BookLent"]
  end

  describe "put_words" do
    test "a label and a message into the vocabulary; a refusal only for a reason a scenario expects",
         ctx do
      {:ok, [{:write, _, model}]} =
        Change.put_words(ctx, {:label, :book_id, "Book", [paper: "Paper"]})

      assert model =~ ~s|label :book_id, "Book", values: [paper: "Paper"]|
      File.write!(ctx.model_file, model)

      {:ok, [{:write, _, model}]} = Change.put_words(ctx, {:message, :book_lost, "Lost."})
      assert model =~ ~s|message :book_lost, "Lost."|
      assert model =~ ~s|label :book_id|

      assert {:error, [message]} =
               Change.put_words(ctx, {:refusal, "Lend book", :book_lost, "Lost."})

      assert message =~ "no scenario of Lend book expects a refusal"

      assert {:error, [_]} = Change.put_words(ctx, {:refusal, "Loans", :book_lost, "Lost."})
    end
  end

  describe "install_pack" do
    test "writes the pack line and the hooks to write; the model takes it in", ctx do
      assert {:error, [message]} = Change.install_pack(ctx, Datumo.TestPack)
      assert message =~ "needs the option subject (--set subject=…)"
      assert {:error, [_]} = Change.install_pack(ctx, Datumo.PackTest.Hooks)

      assert {:error, [m]} =
               Change.install_pack(ctx, Datumo.TestPack, version: 9, settings: [subject: :s])

      assert m =~ "no model version 9"

      assert {:error, [m]} =
               Change.install_pack(ctx, Datumo.TestPack,
                 settings: [subject: :s],
                 access: [{"No such slice", :member}]
               )

      assert m =~ ~s(no slice "No such slice")

      model =
        change!(
          ctx,
          Change.install_pack(ctx, Datumo.TestPack,
            version: 1,
            settings: [subject: :loan_id],
            access: [{"Request thing", :member}]
          )
        )

      source = File.read!(ctx.model_file)

      assert source =~
               "pack Datumo.TestPack,\n    version: 1,\n    hooks: #{ctx.namespace}.Packs.TestPack,\n    subject: :loan_id,\n    access: [\"Request thing\": :member]"

      # After the alias, before the chapters.
      assert source =~ ~r/alias .*\n\n?\s+pack Datumo.TestPack/
      assert [%Datumo.Pack.Use{version: 1}] = model.packs

      assert Enum.any?(Model.all_slices(model), fn {_, s} ->
               s.name == "datumo.testpack/Request thing"
             end)

      {problems, _} = Status.check(model)
      assert Enum.any?(problems, &(&1 =~ "Packs.TestPack.allowed?/1 isn't written"))

      # Once is enough.
      assert {:error, [m]} =
               Change.install_pack(%{ctx | model: model}, Datumo.TestPack,
                 settings: [subject: :s]
               )

      assert m =~ "already brings in Datumo.TestPack"
    end
  end
end
