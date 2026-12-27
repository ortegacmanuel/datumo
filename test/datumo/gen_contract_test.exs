defmodule Datumo.GenContractTest do
  # Compiles generated apps into the VM: not async, modules are redefined.
  use ExUnit.Case, async: false

  alias Datumo.Gen
  alias Datumo.Gen.{Change, Edit}
  alias Datumo.Model

  @format [locals_without_parens: Datumo.Model.locals_without_parens() ++ [field: 2]]

  setup do
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, false) end)

    n = System.unique_integer([:positive])
    root = Path.join(System.tmp_dir!(), "datumo_gen_contract_#{n}")
    File.rm_rf!(root)
    on_exit(fn -> File.rm_rf!(root) end)

    namespace = "ContractApp#{n}"
    app = "contract_app#{n}"
    model_file = Path.join(root, "lib/#{app}/model.ex")
    File.mkdir_p!(Path.dirname(model_file))

    File.write!(model_file, """
    defmodule #{namespace}.Model do
      use Datumo.Model, name: "Contract"

      alias #{namespace}.Slices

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

    {:ok, ctx: ctx}
  end

  defp element(string) do
    {:ok, element} = Gen.parse_element(string)
    element
  end

  defp opts(ctx), do: [app: ctx.app, namespace: ctx.namespace, chapter: "Lending"]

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

  defp change!(ctx, {:ok, ops}) do
    for {:write, path, source} <- ops, do: write(path, source)
    compile(ctx)
  end

  # What `mix datumo.gen.*` does: the contract's entries out, the slice in,
  # the files the contract didn't write.
  defp generate(ctx, spec, model) do
    exists? = &File.exists?(Path.join(ctx.root, &1))
    assert Gen.problems(spec, model, exists?) == []

    source =
      Enum.reduce(Gen.adopted(spec, model), File.read!(ctx.model_file), fn type, source ->
        {:ok, source} = Edit.replace_contract_event(source, type)
        source
      end)

    spec = Gen.adopt(spec, model)

    {:ok, source} =
      Gen.insert(source, spec.chapter, Gen.model_entry(spec, Gen.prefix(source, ctx.namespace)))

    write(ctx.model_file, source)

    for {path, source} <- Gen.files(spec),
        not exists?.(path),
        do: write(Path.join(ctx.root, path), source)

    compile(ctx)
  end

  defp squash(source), do: String.replace(source, ~r/\s+/, " ")

  defp ctx_with(ctx, model), do: Map.put(ctx, :model, model)

  defp declare(ctx, model, chapter, event, by) do
    change!(ctx, Change.declare_event(ctx_with(ctx, model), chapter, element(event), by))
  end

  @added "BookAdded book_id:string:tag title:string"

  test "an event of the contract: in its chapter, its module derived in its producer's folder", %{
    ctx: ctx
  } do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")

    assert [{"Lending", event}] = Model.contract_events(model)
    assert event.module == Module.concat([ctx.namespace, "Slices.AddBook.BookAdded"])
    assert event.fields == [book_id: :string, title: :string]
    assert event.tags == ["book"]
    refute File.exists?(Path.join(ctx.root, "lib/#{ctx.app}/slices/add_book/book_added.ex"))

    assert squash(File.read!(ctx.model_file)) =~
             ~s|event Slices.AddBook.BookAdded, book_id: tag("book_id-1"), title: "title-1"|
  end

  test "brainstormed as a type, then given its producer and new fields", %{ctx: ctx} do
    model = declare(ctx, compile(ctx), "Lending", "BookAdded book_id:string", nil)
    assert [{_, %{name: "BookAdded", module: nil}}] = Model.contract_events(model)
    assert File.read!(ctx.model_file) =~ ~s|event "BookAdded"|

    model = declare(ctx, model, "Lending", @added, "Add book")

    assert [{_, %{module: module, fields: [book_id: :string, title: :string]}}] =
             Model.contract_events(model)

    assert module == Module.concat([ctx.namespace, "Slices.AddBook.BookAdded"])
    refute File.read!(ctx.model_file) =~ ~s|event "BookAdded"|
  end

  test "a view reads it and a slice is given it before its producer is built", %{ctx: ctx} do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")
    [{_, added}] = Model.contract_events(model)

    model =
      generate(
        ctx,
        Gen.state_view(
          "Catalogue",
          opts(ctx) ++
            [reads: [%{type: "BookAdded", module: inspect(added.module), fields: added.fields}]]
        ),
        model
      )

    assert {_, %{reads: ["BookAdded"]}} =
             Enum.find(Model.slices(model), fn {_, s} -> s.name == "Catalogue" end)

    assert [{_, %{name: "BookAdded"}}] = Model.contract_events(model)
  end

  test "its producer takes it over: out of the chapter, its short line, same module", %{
    ctx: ctx
  } do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")
    [{_, %{module: module}}] = Model.contract_events(model)

    spec =
      Gen.state_change(
        "Add book",
        opts(ctx) ++
          [command: element("AddBook book_id:string title:string"), events: [element(@added)]]
      )

    assert Gen.adopted(spec, model) == ["BookAdded"]
    model = generate(ctx, spec, model)

    assert Model.contract_events(model) == []

    assert {_, %{produces: [%{name: "BookAdded", module: ^module}]}} =
             Enum.find(Model.slices(model), fn {_, s} -> s.name == "Add book" end)

    assert squash(File.read!(ctx.model_file)) =~ ~s|event BookAdded, book_id: tag(|
    assert Path.wildcard(Path.join(ctx.root, "lib/**/book_added.ex")) == []
  end

  test "a contract event with its module file keeps it, named in full, when taken over", %{
    ctx: ctx
  } do
    file = Path.join(ctx.root, "lib/#{ctx.app}/slices/add_book/book_added.ex")

    write(
      file,
      Gen.event_source(%{
        module: "#{ctx.namespace}.Slices.AddBook.BookAdded",
        type: "BookAdded",
        fields: [book_id: :string, title: :string],
        tags: [:book_id]
      }) <> "# kept\n"
    )

    write(
      ctx.model_file,
      String.replace(
        File.read!(ctx.model_file),
        ~s|chapter "Lending" do|,
        ~s|chapter "Lending" do\n    event Slices.AddBook.BookAdded, fields: [book_id: :string, title: :string], tags: [:book_id]|
      )
    )

    model = compile(ctx)

    spec =
      Gen.state_change(
        "Add book",
        opts(ctx) ++
          [command: element("AddBook book_id:string title:string"), events: [element(@added)]]
      )

    generate(ctx, spec, model)
    assert squash(File.read!(ctx.model_file)) =~ "event Slices.AddBook.BookAdded, book_id:"
    assert File.read!(file) =~ "# kept"
  end

  test "taking it over with other fields or tags is refused, and says why", %{ctx: ctx} do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")

    spec =
      Gen.state_change(
        "Add book",
        opts(ctx) ++
          [
            command: element("AddBook book_id:string"),
            events: [element("BookAdded book_id:string")]
          ]
      )

    problems = Gen.problems(spec, model, &File.exists?(Path.join(ctx.root, &1)))
    assert Enum.any?(problems, &(&1 =~ "with the fields [book_id: :string, title: :string]"))
    assert Enum.any?(problems, &(&1 =~ ~s|with the tags ["book"], not []|))
  end

  test "another slice can't make it its own module", %{ctx: ctx} do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")

    spec =
      Gen.state_change(
        "Stock book",
        opts(ctx) ++ [command: element("StockBook book_id:string"), events: [element(@added)]]
      )

    assert [problem] = Gen.problems(spec, model, &File.exists?(Path.join(ctx.root, &1)))
    assert problem =~ "as #{ctx.namespace}.Slices.AddBook.BookAdded"
  end

  test "declaring refuses a produced event and a producer already built", %{ctx: ctx} do
    model = declare(ctx, compile(ctx), "Lending", @added, "Add book")

    model =
      generate(
        ctx,
        Gen.state_change(
          "Add book",
          opts(ctx) ++
            [command: element("AddBook book_id:string title:string"), events: [element(@added)]]
        ),
        model
      )

    assert {:error, [message]} =
             Change.declare_event(ctx_with(ctx, model), "Lending", element(@added), "Add book")

    assert message =~ "Add book produces BookAdded"

    assert {:error, [message]} =
             Change.declare_event(
               ctx_with(ctx, model),
               "Lending",
               element("BookRemoved book_id:string"),
               "Add book"
             )

    assert message =~ "Add book is in the model"
  end

  test "a frozen event isn't declared again", %{ctx: ctx} do
    ctx = %{ctx | frozen: MapSet.new(["BookAdded"])}

    assert {:error, [message]} =
             Change.declare_event(ctx_with(ctx, compile(ctx)), "Lending", element(@added), nil)

    assert message =~ "frozen"
  end
end
