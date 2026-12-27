defmodule Datumo.GenTest do
  # Compiles generated apps into the VM: not async, modules are redefined.
  use ExUnit.Case, async: false

  alias Datumo.Gen
  alias Datumo.Gen.Status
  alias Datumo.Model

  @format [locals_without_parens: Datumo.Model.locals_without_parens() ++ [field: 2]]

  setup do
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, false) end)

    n = System.unique_integer([:positive])
    root = Path.join(System.tmp_dir!(), "datumo_gen_#{n}")
    File.rm_rf!(root)
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)

    namespace = "GenApp#{n}"
    app = "gen_app#{n}"
    model_file = Path.join(root, "lib/#{app}/model.ex")
    File.mkdir_p!(Path.dirname(model_file))

    File.write!(model_file, """
    defmodule #{namespace}.Model do
      # The model.
      use Datumo.Model, name: "Gen"

      alias #{namespace}.Slices
    end
    """)

    %{root: root, namespace: namespace, app: app, model_file: model_file}
  end

  defp lend_book(ctx) do
    {:ok, command} = Gen.parse_element("LendBook loan_id:string book_id:string member_id:string")

    {:ok, event} =
      Gen.parse_element("BookLent loan_id:string book_id:string:tag member_id:string:tag")

    Gen.state_change("Lend book",
      app: ctx.app,
      namespace: ctx.namespace,
      chapter: "Lending",
      command: command,
      events: [event],
      access: :member
    )
  end

  # Writes the spec's files and its model entry, compiles the app, returns
  # the model.
  defp generate(ctx, spec) do
    for {path, source} <- Gen.files(spec) do
      file = Path.join(ctx.root, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, Code.format_string!(source, @format) |> IO.iodata_to_binary())
    end

    model = File.read!(ctx.model_file)
    entry = Gen.model_entry(spec, Gen.prefix(model, ctx.namespace))
    {:ok, model} = Gen.insert(model, spec.chapter, entry)
    File.write!(ctx.model_file, Code.format_string!(model, @format) |> IO.iodata_to_binary())

    compile(ctx)
  end

  defp compile(ctx) do
    files = Path.wildcard(Path.join(ctx.root, "lib/**/*.ex"))

    # A module already loaded would be found as it was: the model would read
    # the old scenarios. Unload the app first, as a fresh compile would.
    for {module, _} <- :code.all_loaded(),
        String.starts_with?(Atom.to_string(module), "Elixir.#{ctx.namespace}.") do
      :code.purge(module)
      :code.delete(module)
    end

    # The protocol is consolidated in tests: its implementations for these
    # events warn and go unused. The model reads `spec/0` directly.
    {{:ok, _modules, _warnings}, _io} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        Kernel.ParallelCompiler.compile(files, return_diagnostics: true)
      end)

    Module.concat([ctx.namespace, "Model"]).__datumo_model__()
  end

  defp slice!(model, name) do
    {:ok, slice} = Status.slice(model, name)
    slice
  end

  defp file(ctx, slice_folder, name),
    do: Path.join(ctx.root, "lib/#{ctx.app}/slices/#{slice_folder}/#{name}")

  describe "parse_element/1" do
    test "a name, then fields; `:tag` marks a tag; arrays" do
      assert Gen.parse_element("BookLent book_id:string:tag labels:array:string due_on:date") ==
               {:ok,
                %{
                  name: "BookLent",
                  fields: [book_id: :string, labels: {:array, :string}, due_on: :date],
                  tags: [:book_id],
                  generated: [],
                  optional: []
                }}
    end

    test "`:generated` and `:optional` mark a command's fields, in any order with `:tag`" do
      assert {:ok, parsed} =
               Gen.parse_element(
                 "LendBook loan_id:string:generated note:string:optional at:utc_datetime:generated"
               )

      assert parsed.fields == [loan_id: :string, note: :string, at: :utc_datetime]
      assert parsed.generated == [:loan_id, :at]
      assert parsed.optional == [:note]

      assert {:ok, %{fields: [ids: {:array, :string}], tags: [:ids], optional: [:ids]}} =
               Gen.parse_element("X ids:array:string:optional:tag")
    end

    test "refuses what isn't a name or a type" do
      assert {:error, msg} = Gen.parse_element("bookLent book_id:string")
      assert msg =~ "isn't a module name"
      assert {:error, msg} = Gen.parse_element("BookLent book_id:uuid")
      assert msg =~ "uuid isn't a type"
      assert {:error, _} = Gen.parse_element("Book Lent book_id:string")
      assert {:error, _} = Gen.parse_element("BookLent book_id")
    end
  end

  describe "screens (0.7.102)" do
    test "a state change says its screen first, a view last; a screen model then", ctx do
      assert Gen.screen_model?(%Model{})

      spec = %{lend_book(ctx) | screen: "Lend a book"}
      entry = Gen.model_entry(spec, "Slices.")
      assert entry =~ ~r/\Astate_change "Lend book" do\nscreen "Lend a book"\n/
      model = generate(ctx, spec)
      assert slice!(model, "Lend book").screen == "Lend a book"

      {:ok, event} = Gen.parse_element("BookLent loan_id:string book_id:string member_id:string")
      [lent] = slice!(model, "Lend book").produces

      view =
        Gen.state_view("Loans",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Lending",
          reads: [%{type: event.name, module: inspect(lent.module), fields: lent.fields}],
          access: :member,
          screen: "Loans"
        )

      entry = Gen.model_entry(view, "Slices.")
      assert entry =~ ~r/access :member\nscreen "Loans"\nend\n\z/
      model = generate(ctx, view)
      assert slice!(model, "Loans").screen == "Loans"
      assert Gen.screen_model?(model)
      assert Enum.map(Model.screens(model), & &1.name) == ["Lend a book", "Loans"]
    end

    test "a step a person sees without a screen: not a screen model", ctx do
      model = generate(ctx, lend_book(ctx))
      assert slice!(model, "Lend book").screen == nil
      refute Gen.model_entry(lend_book(ctx), "Slices.") =~ "screen"
      refute Gen.screen_model?(model)
    end

    test "diff: a step's screen where the reference names one" do
      model = %Model{
        chapters: [
          %Model.Chapter{
            name: "Lending",
            slices: [%Model.Slice{type: :state_view, name: "Loans", screen: "Loans"}]
          }
        ]
      }

      named = fn screen ->
        update_in(model.chapters, fn [c] ->
          [%{c | slices: [%{hd(c.slices) | screen: screen}]}]
        end)
      end

      assert Model.diff(model, named.(nil)) == []

      assert [{"Loans", message}] = Model.diff(model, named.("Desk"))
      assert message =~ ~s(screen is "Loans" in the model, "Desk" in the reference)
    end
  end

  test "module_name/1 turns a title into a module name" do
    assert Gen.module_name("Lend book") == "LendBook"
    assert Gen.module_name("Añadir el correo del comprador") == "AnadirElCorreoDelComprador"
    assert Gen.module_name("TODO · Evaluar ABRAE") == "TODOEvaluarABRAE"
  end

  describe "a state change" do
    test "is added to the model with its lines, and compiles", ctx do
      model = generate(ctx, lend_book(ctx))
      source = File.read!(ctx.model_file)

      assert source =~ "# The model."
      assert source =~ ~s|chapter "Lending" do|
      assert source =~ ~s|command LendBook, loan_id: "loan_id-1"|
      assert source =~ ~r/book_id: tag\("book_id-1"\),\s+member_id: tag\("member_id-1"\)/

      slice = slice!(model, "Lend book")
      assert slice.access == :member
      assert slice.command.fields == [loan_id: :string, book_id: :string, member_id: :string]
      assert slice.command.origin == :derived
      assert [%{name: "BookLent", tags: ["book", "member"], origin: :derived}] = slice.produces

      # The command and the event are the model's: no file, no draft scenario.
      refute File.exists?(file(ctx, "lend_book", "lend_book.ex"))
      refute File.exists?(file(ctx, "lend_book", "book_lent.ex"))
      refute File.exists?(file(ctx, "lend_book", "scenarios.ex"))
      assert slice.scenarios in [nil, []]
    end

    test "starts with every leaf unwritten and a story that fails", ctx do
      model = generate(ctx, lend_book(ctx))
      slice = slice!(model, "Lend book")

      leaves = Status.leaves(slice, model)

      assert Enum.map(leaves.unwritten, &{&1.function, &1.arity}) ==
               [query: 1, initial_state: 0, apply_event: 2, execute: 2]

      assert {:error, message} = Datumo.Model.Story.check(model, "Lend book")
      assert message =~ "Datumo.NotWritten"
      assert Status.shape(slice) == []
    end

    test "is done once the leaves are written and its story passes", ctx do
      model = generate(ctx, lend_book(ctx))
      problems = Status.done(slice!(model, "Lend book"), model)

      assert Enum.any?(problems, &(&1 =~ "its story fails"))
      assert Enum.any?(problems, &(&1 =~ "Decider.execute/2 isn't written"))

      write_decider(ctx)
      model = compile(ctx)

      assert Status.done(slice!(model, "Lend book"), model) == []
    end

    test "a public function, or a changed struct, isn't the generators' shape", ctx do
      generate(ctx, Map.put(lend_book(ctx), :form, :files))
      write_decider(ctx, "\n  def helper, do: :ok\n")

      # Same keys, another order: the model's fields still match, the shape doesn't.
      event = file(ctx, "lend_book", "book_lent.ex")

      File.write!(
        event,
        String.replace(
          File.read!(event),
          "defstruct [:loan_id, :book_id, :member_id]",
          "defstruct [:book_id, :loan_id, :member_id]"
        )
      )

      slice = slice!(compile(ctx), "Lend book")
      messages = Status.shape(slice)
      assert Enum.any?(messages, &(&1 =~ "`def helper/0` isn't the generators'"))

      assert Enum.any?(
               messages,
               &(&1 =~ "`defstruct [:book_id, :loan_id, :member_id]` isn't the generators'")
             )

      assert Enum.any?(
               messages,
               &(&1 =~ "`defstruct [:loan_id, :book_id, :member_id]` is missing")
             )
    end

    test "only the leaves may change after it's generated", ctx do
      model = generate(ctx, lend_book(ctx))
      slice = slice!(model, "Lend book")
      folder = Status.folder(slice)

      changed = [
        Path.join(folder, "decider.ex"),
        Path.join(folder, "lending_rules.ex"),
        Path.join(folder, "scenarios.ex"),
        ctx.model_file,
        "lib/elsewhere.ex"
      ]

      problems = Status.done(slice, model, changed: changed, model_file: ctx.model_file)
      assert Enum.any?(problems, &(&1 =~ "scenarios.ex changed: the scenarios are the spec"))

      assert Enum.any?(
               problems,
               &(&1 =~ "model.ex changed: the model changes through the generators")
             )

      assert Enum.any?(problems, &(&1 =~ "lib/elsewhere.ex changed, outside the slice's folder"))
      refute Enum.any?(problems, &(&1 =~ "decider.ex changed"))
      refute Enum.any?(problems, &(&1 =~ "lending_rules.ex"))
    end
  end

  describe "a command with fields the server fills" do
    defp lend_book_filled(ctx) do
      {:ok, command} =
        Gen.parse_element(
          "LendBook loan_id:string:generated book_id:string note:string:optional lent_at:utc_datetime:generated"
        )

      {:ok, event} = Gen.parse_element("BookLent loan_id:string book_id:string:tag")

      Gen.state_change("Lend book",
        app: ctx.app,
        namespace: ctx.namespace,
        chapter: "Lending",
        command: command,
        events: [event]
      )
    end

    test "the line marks them, the derived command declares them, Input.generated/2 is a leaf",
         ctx do
      model = generate(ctx, lend_book_filled(ctx))
      source = File.read!(ctx.model_file)
      assert source =~ ~s|loan_id: generated("loan_id-1")|
      assert source =~ ~s|note: optional("note-1")|
      assert source =~ ~s|lent_at: generated(~U[2026-01-01 09:00:00Z])|

      input = File.read!(file(ctx, "lend_book", "input.ex"))
      assert input =~ "def generated(field, _actor)"

      slice = slice!(model, "Lend book")
      assert slice.command.generated == [:loan_id, :lent_at]
      assert slice.command.optional == [:note]
      assert slice.command.module.__datumo_generated__() == [:loan_id, :lent_at]
      assert Status.shape(slice) == []

      assert {:generated, 2} in Enum.map(
               Status.leaves(slice, model).unwritten,
               &{&1.function, &1.arity}
             )

      # The JSON carries them, and back.
      map = Model.to_map(model)
      assert Model.from_map(map) |> Model.to_map() == map
    end

    test "a command of the form of before: the model and the code must agree", ctx do
      generate(ctx, Map.put(lend_book_filled(ctx), :form, :files))
      path = file(ctx, "lend_book", "lend_book.ex")

      File.write!(
        path,
        String.replace(
          File.read!(path),
          "generated: [:loan_id, :lent_at]",
          "generated: [:loan_id]"
        )
      )

      # As `compile/1` does: the loaded modules go, so the model reads the new ones.
      for {module, _} <- :code.all_loaded(),
          String.starts_with?(Atom.to_string(module), "Elixir.#{ctx.namespace}.") do
        :code.purge(module)
        :code.delete(module)
      end

      {{:error, [error | _], _}, _io} =
        ExUnit.CaptureIO.with_io(:stderr, fn ->
          Kernel.ParallelCompiler.compile(Path.wildcard(Path.join(ctx.root, "lib/**/*.ex")),
            return_diagnostics: true
          )
        end)

      assert error.message =~ "the generated fields of"
      assert error.message =~ "[:loan_id, :lent_at] in the model, [:loan_id] in the code"
    end
  end

  describe "a state view and an automation" do
    test "read the model's events, and the automation works the view", ctx do
      model = generate(ctx, lend_book(ctx))
      [{_, lend}] = Enum.filter(Model.slices(model), fn {_, s} -> s.name == "Lend book" end)
      [event] = lend.produces

      view =
        Gen.state_view("Loans",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Lending",
          reads: [%{type: event.name, module: inspect(event.module), fields: event.fields}]
        )

      assert Gen.problems(view, model) == []
      model = generate(ctx, view)
      loans = slice!(model, "Loans")
      assert loans.reads == ["BookLent"]

      read_model = File.read!(file(ctx, "loans", "read_model.ex"))
      assert read_model =~ "use Datumo.StateView"
      refute read_model =~ "def query"
      assert %Datumo.Query{types: ["BookLent"]} = loans.read_model.module.query(nil)

      {:ok, command} = Gen.parse_element("SendReminder loan_id:string")
      {:ok, sent} = Gen.parse_element("ReminderSent loan_id:string:tag sent_on:date")

      automation =
        Gen.automation("Remind loans",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Reminders",
          processor_name: "Reminder",
          todo: "Loans",
          command: command,
          events: [sent]
        )

      assert Gen.problems(automation, model) == []
      model = generate(ctx, automation)
      remind = slice!(model, "Remind loans")
      assert remind.todo == "Loans"
      assert remind.processor.name == "Reminder"

      assert Enum.map(Status.unwritten(remind), &{inspect(&1.module), &1.function}) |> List.last() ==
               {"#{ctx.namespace}.Slices.RemindLoans.Processor", :work}

      assert File.read!(ctx.model_file) =~
               ~s|event ReminderSent, loan_id: tag("loan_id-1"), sent_on: ~D[2026-01-01]|

      assert Status.shape(loans) == []
      assert Status.shape(remind) == []

      {problems, not_checked} = Status.check(model)
      assert not_checked == []
      assert Enum.any?(problems, &(&1 =~ "Loans.ReadModel.initial_state/0 isn't written"))
      refute Enum.any?(problems, &(&1 =~ "Loans.ReadModel.query/1"))
    end
  end

  describe "problems/2" do
    test "a taken name, a known event, an unknown read or to-do, a file that exists", ctx do
      model = generate(ctx, lend_book(ctx))
      spec = lend_book(ctx)

      problems = Gen.problems(spec, model, &File.exists?(Path.join(ctx.root, &1)))
      assert ~s|slice "Lend book" exists, in chapter "Lending"| in problems
      assert Enum.any?(problems, &(&1 =~ "the event type BookLent exists"))
      assert Enum.any?(problems, &(&1 =~ "lend_book/decider.ex exists"))

      view =
        Gen.state_view("Reservations",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Lending",
          reads: [%{type: "BookReserved", module: nil, fields: nil}]
        )

      assert Gen.problems(view, model, fn _ -> false end) ==
               ["the view reads BookReserved, which no slice of the model produces"]

      {:ok, command} = Gen.parse_element("Remind loan_id:string")

      automation =
        Gen.automation("Remind",
          app: ctx.app,
          namespace: ctx.namespace,
          chapter: "Lending",
          processor_name: "Reminder",
          todo: "Nowhere",
          command: command,
          events: []
        )

      assert Gen.problems(automation, model, fn _ -> false end) ==
               [~s|the to-do list "Nowhere" isn't a state view of the model|]
    end
  end

  test "a draft goes through JSON; `draft:` is the only option", ctx do
    model = generate(ctx, Map.put(lend_book(ctx), :form, :files))
    map = Model.to_map(model)
    [slice] = map["chapters"] |> hd() |> Map.fetch!("slices")
    assert [%{"name" => "Happy path", "draft" => true}] = slice["scenarios"]
    assert [%{draft: true}] = slice!(Model.from_map(map), "Lend book").scenarios

    error =
      assert_raise CompileError, fn ->
        Code.compile_string("""
        defmodule #{ctx.namespace}.BadScenarios do
          use Datumo.Model.Scenarios, slice: "Lend book"
          scenario "x", wip: true do
            read nil
            expect _
          end
        end
        """)
      end

    assert error.description =~ "the only one is `draft: true`"
  end

  describe "golden files" do
    # The generators' output, as reviewed. A change to a template shows here:
    # update test/fixtures/gen when it's meant.
    @golden "test/fixtures/gen"

    defp golden_specs do
      {:ok, cmd} = Gen.parse_element("LendBook loan_id:string book_id:string due_on:date")
      {:ok, ev} = Gen.parse_element("BookLent loan_id:string book_id:string:tag due_on:date")
      {:ok, remind} = Gen.parse_element("SendReminder loan_id:string")
      {:ok, sent} = Gen.parse_element("ReminderSent loan_id:string:tag")
      opts = [app: "golden", namespace: "Golden", chapter: "Lending"]

      [
        Gen.state_change("Lend book", opts ++ [command: cmd, events: [ev], access: :member]),
        Gen.state_view(
          "Loans",
          opts ++
            [
              reads: [
                %{type: "BookLent", module: "Golden.Slices.LendBook.BookLent", fields: ev.fields}
              ]
            ]
        ),
        Gen.automation(
          "Remind loans",
          opts ++
            [processor_name: "Reminder", todo: "Loans", command: remind, events: [sent]]
        )
      ]
    end

    defp formatted(source), do: IO.iodata_to_binary(Code.format_string!(source, @format))

    test "each file is as reviewed" do
      for spec <- golden_specs(), {path, source} <- Gen.files(spec) do
        golden = Path.join(@golden, String.replace_prefix(path, "lib/golden/slices/", ""))
        assert formatted(source) == formatted(File.read!(golden)), "#{golden} differs"
      end
    end

    test "the model entries are as reviewed" do
      entries = Enum.map_join(golden_specs(), "\n", &Gen.model_entry(&1, "Slices."))
      assert formatted(entries) == formatted(File.read!(Path.join(@golden, "model_entries.exs")))
    end
  end

  test "insert/3 adds to an existing chapter, keeping the rest of the file" do
    source = """
    defmodule App.Model do
      use Datumo.Model, name: "App"

      # Lending, as the board has it.
      chapter "Lending" do
        state_change "Add book" do
          command Slices.AddBook.AddBook
        end
      end

      chapter "Other" do
      end
    end
    """

    {:ok, new} = Gen.insert(source, "Lending", ~s|state_view "Loans" do\nend\n|)
    assert new =~ "# Lending, as the board has it."

    [lending, _] = String.split(new, ~s|chapter "Other"|)
    assert lending =~ ~s|state_view "Loans" do|
    assert Gen.prefix(source, "App") == "App.Slices."
  end

  test "place/4 puts a step at the chapter's end, before a step or right after it (since 0.7.97)" do
    source = """
    defmodule App.Model do
      use Datumo.Model, name: "App"

      chapter "Lending" do
        state_change "Add book" do
          command AddBook, book_id: "b1"
        end

        repeats "Add book", as: "Another book"

        state_change "Lend book" do
          command LendBook, book_id: "b1"
        end
      end
    end
    """

    order = fn src ->
      Regex.scan(~r/(?:state_change|state_view|repeats) "([^"]+)"(?:, as: "([^"]+)")?/, src)
      |> Enum.map(fn
        [_, _, as] -> as
        [_, name] -> name
      end)
    end

    entry = ~s|state_view "Shelf" do\nend\n|

    {:ok, at_end} = Gen.place(source, "Lending", entry, nil)

    assert order.(at_end) == ["Add book", "Another book", "Lend book", "Shelf"]

    {:ok, after_block} = Gen.place(source, "Lending", entry, {:after, "Add book"})

    assert order.(after_block) == ["Add book", "Shelf", "Another book", "Lend book"]

    {:ok, after_repeat} = Gen.place(source, "Lending", entry, {:after, "Another book"})
    assert order.(after_repeat) == ["Add book", "Another book", "Shelf", "Lend book"]

    {:ok, before} = Gen.place(source, "Lending", entry, {:before, "Lend book"})
    assert order.(before) == ["Add book", "Another book", "Shelf", "Lend book"]

    for src <- [at_end, after_block, after_repeat, before],
        do: assert({:ok, _} = Code.string_to_quoted(src))

    assert {:error, "no step \"Nope\" in chapter \"Lending\""} =
             Gen.place(source, "Lending", entry, {:after, "Nope"})
  end

  defp write_decider(ctx, extra \\ "") do
    File.write!(file(ctx, "lend_book", "decider.ex"), """
    defmodule #{ctx.namespace}.Slices.LendBook.Decider do
      use Datumo.StateChange

      alias #{ctx.namespace}.Slices.LendBook.{BookLent, LendBook}

      @impl true
      def query(%LendBook{book_id: book_id}) do
        Datumo.Query.types(["BookLent"]) |> Datumo.Query.tags(["book:\#{book_id}"])
      end

      @impl true
      def initial_state, do: %{lent: false}

      @impl true
      def apply_event(state, %{"event_type" => "BookLent"}), do: %{state | lent: true}
      def apply_event(state, _event), do: state

      @impl true
      def execute(%LendBook{}, %{lent: true}), do: {:error, :book_already_lent}

      def execute(%LendBook{} = c, _state),
        do: {:ok, [%BookLent{loan_id: c.loan_id, book_id: c.book_id, member_id: c.member_id}]}
    #{extra}
    end
    """)
  end

  defp approve(ctx, folder) do
    scenarios = file(ctx, folder, "scenarios.ex")
    File.write!(scenarios, String.replace(File.read!(scenarios), ", draft: true", ""))
  end
end
