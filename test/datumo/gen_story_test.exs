defmodule Datumo.GenStoryTest do
  # Compiles generated apps into the VM: not async, modules are redefined.
  use ExUnit.Case, async: false

  alias Datumo.Gen
  alias Datumo.Model

  @format [locals_without_parens: Datumo.Model.locals_without_parens() ++ [field: 2]]

  setup do
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, false) end)

    n = System.unique_integer([:positive])
    root = Path.join(System.tmp_dir!(), "datumo_gen_story_#{n}")
    File.rm_rf!(root)
    on_exit(fn -> File.rm_rf!(root) end)

    namespace = "StoryApp#{n}"
    app = "story_app#{n}"
    model_file = Path.join(root, "lib/#{app}/model.ex")
    File.mkdir_p!(Path.dirname(model_file))

    File.write!(model_file, """
    defmodule #{namespace}.Model do
      use Datumo.Model, name: "Story"

      alias #{namespace}.Slices

      chapter "Lending" do
      end
    end
    """)

    ctx = %{root: root, app: app, namespace: namespace, model_file: model_file, lwp: []}

    {:ok, command} = Gen.parse_element("LendBook loan_id:string book_id:string due_on:date")
    {:ok, lent} = Gen.parse_element("BookLent loan_id:string:tag book_id:string due_on:date")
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

  defp generate(ctx, spec) do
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

  defp apply!(ctx, {:ok, ops, report}) do
    for {:write, path, source} <- ops, do: write(path, source)
    {Map.put(ctx, :model, compile(ctx)), report}
  end

  defp put(ctx, title, given), do: apply!(ctx, Datumo.Gen.Story.put(ctx, title, given))

  defp slice!(model, name) do
    {_, s} = Enum.find(Model.steps(model), fn {_, s} -> s.name == name end)
    s
  end

  defp squash(source), do: String.replace(source, ~r/\s+/, " ")

  test "a placeholder takes the given value and keeps its marker", ctx do
    {ctx, report} =
      put(ctx, "Lend book", %{
        command: %{"loan_id" => "l1", "due_on" => "2026-03-05"},
        events: %{"BookLent" => %{"loan_id" => "l1", "due_on" => "2026-03-05"}}
      })

    assert report == []
    step = slice!(ctx.model, "Lend book")
    assert step.command.story.values[:loan_id] == "l1"
    assert step.command.story.values[:due_on] == ~D[2026-03-05]
    assert squash(File.read!(ctx.model_file)) =~ ~s|loan_id: tag("l1")|
  end

  test "a value a person wrote is reported, not changed", ctx do
    {ctx, _} = put(ctx, "Lend book", %{command: %{"book_id" => "b1"}})
    before = File.read!(ctx.model_file)
    {ctx, report} = put(ctx, "Lend book", %{command: %{"book_id" => "b2"}})

    assert File.read!(ctx.model_file) == before
    assert [line] = report
    assert line =~ ~s|Lend book / command LendBook book_id: the model says "b1", given "b2"|
  end

  test "a view's rows go on a line that has none; given again they're compared", ctx do
    {ctx, []} = put(ctx, "Loans", %{rows: [%{"loan_id" => "l1"}]})
    assert squash(File.read!(ctx.model_file)) =~ ~s|rows: [[loan_id: "l1"]]|
    {_ctx, [line]} = put(ctx, "Loans", %{rows: [%{"loan_id" => "l2"}]})
    assert line =~ "Loans / read_model rows"
  end

  test "a repeat without lines gets them; with lines, what differs is reported", ctx do
    write(
      ctx.model_file,
      String.replace(
        File.read!(ctx.model_file),
        ~r/(\n  end\nend\n)$/,
        ~s|\n    repeats "Lend book", as: "Bo borrows"\n    repeats "Loans", as: "Bo's loan"\\1|
      )
    )

    ctx = %{ctx | model: compile(ctx)}

    {ctx, []} =
      put(ctx, "Bo borrows", %{
        command: %{"loan_id" => "l2", "book_id" => "b2"},
        events: %{"BookLent" => %{"loan_id" => "l2", "book_id" => "b2"}}
      })

    {ctx, []} = put(ctx, "Loans", %{rows: [%{"loan_id" => "l1"}]})
    {ctx, []} = put(ctx, "Bo's loan", %{reads: ["BookLent"], rows: [%{"loan_id" => "l2"}]})

    assert slice!(ctx.model, "Bo borrows").command.story.values[:book_id] == "b2"
    assert slice!(ctx.model, "Bo's loan").story.reads == ["BookLent"]

    {_ctx, [line]} = put(ctx, "Bo's loan", %{reads: []})
    assert line =~ ~s|Bo's loan / reads: the model says ["BookLent"], given []|

    # diff compares what each step reads, where the reference says it.
    reference =
      ctx.model
      |> Model.to_map()
      |> update_in(["chapters"], fn chapters ->
        for c <- chapters do
          update_in(c["slices"], fn slices ->
            for s <- slices do
              if s["name"] == "Bo's loan", do: Map.put(s, "step_reads", []), else: s
            end
          end)
        end
      end)
      |> Model.from_map()

    assert {"Bo's loan", message} = List.keyfind(Model.diff(ctx.model, reference), "Bo's loan", 0)
    assert message =~ ~s|reads ["BookLent"] at this step in the model, [] in the reference|
    assert Model.diff(ctx.model, ctx.model |> Model.to_map() |> Model.from_map()) == []
  end

  test "a view's placeholder rows are replaced, in the view's field order", ctx do
    [lent] = slice!(ctx.model, "Lend book").produces
    {:ok, shape} = Gen.parse_shape("list", "loan_id:string due_on:date", nil)

    generate(
      ctx,
      Gen.state_view("Due loans",
        app: ctx.app,
        namespace: ctx.namespace,
        chapter: "Lending",
        reads: [%{type: "BookLent", module: inspect(lent.module), fields: lent.fields}],
        shape: shape
      )
    )

    ctx = %{ctx | model: compile(ctx)}
    assert [_ | _] = slice!(ctx.model, "Due loans").read_model.story.rows

    {ctx, []} = put(ctx, "Due loans", %{rows: [%{"due_on" => "2026-03-05", "loan_id" => "l1"}]})

    assert squash(File.read!(ctx.model_file)) =~
             ~s|rows: [[loan_id: "l1", due_on: ~D[2026-03-05]]]|
  end

  test "an unknown step is refused", ctx do
    assert {:error, [message]} = Datumo.Gen.Story.put(ctx, "Nope", %{})
    assert message =~ "no step"
  end
end
