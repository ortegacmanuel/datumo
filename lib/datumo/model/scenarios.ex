defmodule Datumo.Model.Scenarios do
  @moduledoc """
  A slice's scenarios, in the slice's folder, linked from the model.

      defmodule Library.Slices.LendBook.Scenarios do
        use Datumo.Model.Scenarios, slice: "Lend book"

        alias Library.Slices.AddBook.BookAdded
        alias Library.Slices.LendBook.{BookLent, LendBook}

        scenario "A book already lent can't be lent again" do
          given [
            %BookAdded{book_id: "b1", title: "The Hobbit", author: "J. R. R. Tolkien"},
            %BookLent{loan_id: "l1", book_id: "b1", member_id: "m1"}
          ]

          decide %LendBook{loan_id: "l2", book_id: "b1", member_id: "m2"}
          expect {:error, :book_already_lent}
        end
      end

      # the model: the scenarios (and the decider) are the slice's by its title
      state_change "Lend book" do
        command Slices.LendBook.LendBook
        event Slices.LendBook.BookLent
      end

  A scenario is the board's: `given` the events in the store (optional: none),
  then `decide` a command (a state change or an automation) or `read` a view
  (with the read model's args, `nil` when it takes none), then `expect` a
  pattern the result matches. `when` is Elixir's, so the words are
  `Datumo.Scenario`'s.

  The model checks every scenario when it compiles (`Datumo.Model`): a state
  view's scenarios `read`, the others `decide` the slice's own command, the
  events `expect` names are ones the slice produces, the `given` events are
  produced by some slice of the model, and names are unique. `use
  Datumo.Model.Test` runs them as tests, through `Datumo.Scenario`: the
  production queries read the `given`.

  A refusal says its words to whoever was refused (since 0.7.87): `expect
  {:error, :book_already_lent}, says: "Someone has this book already."`.
  They're the slice's words for that reason, on every screen and transport
  (`Datumo.Vocabulary.message/3`); a reason has one sentence in a slice.
  `because:` (since 0.7.108, optional) says why the step refuses, for the
  people reading the model (the IDE, the diagram), never for a screen:
  `expect {:error, :course_full}, says: "The course is full: join its
  waitlist.", because: "no seat left"`. A reason has one `because:` in a
  slice too.

  Without a `scenarios` line the model takes the module by the slice's title
  (`Library.Slices.LendBook.Scenarios`), and `scenarios do … end` writes them
  in the slice itself (`Datumo.Model.scenarios/1`).

  A `given` event is a struct, or the shape FACT appends (`%{type: "…", data:
  %{…}, tags: ["…"]}`) for an event no struct carries.

  `given` and `expect` are best written literally: the model reads them to
  know which events a scenario names. A `given` built by a function still
  runs, but the model can't check it.
  """

  defmacro __using__(opts) do
    slice = Keyword.fetch!(opts, :slice)

    quote do
      import Datumo.Model.Scenarios, only: [scenario: 2, scenario: 3]
      @datumo_scenarios_slice unquote(slice)
      Module.register_attribute(__MODULE__, :datumo_scenarios, accumulate: true)
      @before_compile Datumo.Model.Scenarios
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      @doc false
      def __datumo_scenarios__,
        do: %{slice: @datumo_scenarios_slice, scenarios: Enum.reverse(@datumo_scenarios)}
    end
  end

  @doc """
  One scenario: `given`, then `decide` or `read`, then `expect`.

  `draft: true` marks a scenario nobody has approved yet: the generators
  write the happy path that way (`mix datumo.gen.*`), a guess from the
  fields. A draft runs like any scenario; `mix datumo.done` and `mix
  datumo.check` fail while one is left. A person approves it by fixing it
  and taking `draft: true` out.
  """
  defmacro scenario(name, opts \\ [], do_block)

  defmacro scenario(name, opts, do: block) do
    unless is_binary(name) do
      raise CompileError,
        file: __CALLER__.file,
        line: __CALLER__.line,
        description: "a scenario's name is a string: #{Macro.to_string(name)}"
    end

    unless Keyword.keyword?(opts) and Keyword.keys(opts) -- [:draft] == [] and
             Keyword.get(opts, :draft, false) in [true, false] do
      fail(
        __CALLER__,
        name,
        "has options #{Macro.to_string(opts)}; the only one is `draft: true`"
      )
    end

    parts = parts(block, name, __CALLER__)
    {action, input} = parts.action

    meta = %{
      name: name,
      action: action,
      given: given_types(parts.given, __CALLER__),
      input: struct_module(input, __CALLER__),
      then: then_types(action, parts.expect, __CALLER__),
      error: error_reason(action, parts.expect),
      says: parts[:says],
      because: parts[:because],
      line: __CALLER__.line,
      draft: Keyword.get(opts, :draft, false),
      emails: emails(block)
    }

    if meta.says && meta.error == nil,
      do: fail(__CALLER__, name, "`says:` the words for a refusal: it expects `{:error, reason}`")

    pattern = parts.expect
    expect = Macro.to_string(pattern)

    quote do
      @datumo_scenarios unquote(Macro.escape(meta))

      @doc false
      def __datumo_scenario__(unquote(name)) do
        %{
          given: unquote(parts.given),
          action: unquote(action),
          input: unquote(input),
          expect: unquote(expect),
          expected: unquote(expected(pattern, __CALLER__)),
          matches?: fn value -> match?(unquote(pattern), value) end
        }
      end
    end
  end

  # The pattern as a value, when it is one (no variable, pin or `_`, and it
  # builds: `%Date{}` matches any date but isn't one): what a value check
  # reads (`Datumo.Rules.ExampleTypes`). `:pattern` otherwise.
  defp expected(pattern, caller) do
    {_, literal?} =
      Macro.prewalk(pattern, true, fn
        {:^, _, _} = node, _ -> {node, false}
        {name, _, context} = node, _ when is_atom(name) and is_atom(context) -> {node, false}
        node, acc -> {node, acc}
      end)

    if literal? do
      try do
        {value, _} = Code.eval_quoted(pattern, [], caller)
        Macro.escape(value)
      rescue
        _ -> :pattern
      end
    else
      :pattern
    end
  end

  # The e-mail-shaped strings the scenario writes, anywhere in it: what
  # `Datumo.Rules.ExampleEmails` reads.
  defp emails(block) do
    {_, found} =
      Macro.prewalk(block, [], fn
        text, acc when is_binary(text) ->
          {text, if(email?(text), do: [text | acc], else: acc)}

        node, acc ->
          {node, acc}
      end)

    found |> Enum.reverse() |> Enum.uniq()
  end

  @doc false
  def email?(text), do: Regex.match?(~r/^[^@\s]+@[^@\s]+\.[^@\s]+$/, text)

  # `expect …, says: "…"` and, optionally, `because: "…"` (since 0.7.108):
  # the words a person reads, and why the step refuses (Adam's reason clause).
  defp expect_options(opts, name, caller) do
    text? = &(is_binary(&1) and String.trim(&1) != "")

    with true <- Keyword.keyword?(opts),
         [] <- Keyword.keys(opts) -- [:says, :because],
         true <- Keyword.keys(opts) == Enum.uniq(Keyword.keys(opts)),
         says when says != nil <- opts[:says],
         true <- text?.(says),
         because = opts[:because],
         true <- because == nil or text?.(because) do
      {says, because}
    else
      _ ->
        fail(
          caller,
          name,
          "has `expect …, #{Macro.to_string(opts)}`; the options are `says: \"…\"` " <>
            "and an optional `because: \"…\"`"
        )
    end
  end

  # given / decide | read / expect, in any order, each once.
  defp parts(block, name, caller) do
    exprs =
      case block do
        {:__block__, _, exprs} -> exprs
        expr -> [expr]
      end

    parts =
      Enum.reduce(exprs, %{}, fn
        {:expect, _, [arg, opts]}, acc ->
          if Map.has_key?(acc, :expect), do: fail(caller, name, "says `expect` twice")

          {says, because} = expect_options(opts, name, caller)

          acc
          |> Map.put(:expect, arg)
          |> Map.put(:says, says)
          |> Map.put(:because, because)

        {word, _, [arg]}, acc when word in [:given, :decide, :read, :expect] ->
          key = if word in [:decide, :read], do: :action, else: word
          value = if key == :action, do: {word, arg}, else: arg

          if Map.has_key?(acc, key),
            do: fail(caller, name, "says `#{word}` twice, or both `decide` and `read`")

          Map.put(acc, key, value)

        other, _acc ->
          fail(
            caller,
            name,
            "has `#{Macro.to_string(other)}`; a scenario is given / decide | read / expect"
          )
      end)

    unless Map.has_key?(parts, :action), do: fail(caller, name, "needs `decide` or `read`")
    unless Map.has_key?(parts, :expect), do: fail(caller, name, "needs `expect`")
    Map.put_new(parts, :given, [])
  end

  defp fail(caller, name, message) do
    raise CompileError,
      file: caller.file,
      line: caller.line,
      description: "scenario #{inspect(name)} #{message}"
  end

  # The events a literal `given` names: a struct's module, a FACT map's type.
  # `nil` when `given` isn't a literal list.
  defp given_types(list, caller) when is_list(list), do: Enum.map(list, &event_type(&1, caller))
  defp given_types(_expr, _caller), do: nil

  defp event_type({:%{}, _, pairs} = map, _caller) do
    case Keyword.get(pairs, :type) do
      type when is_binary(type) -> type
      _ -> {:unknown, Macro.to_string(map)}
    end
  end

  defp event_type(expr, caller) do
    struct_module(expr, caller) || {:unknown, Macro.to_string(expr)}
  end

  defp struct_module({:%, _, [module, _]}, caller), do: Macro.expand(module, caller)
  defp struct_module(_expr, _caller), do: nil

  # A decision's events, from `{:ok, [%Event{}, …]}`; `nil` otherwise.
  defp then_types(:decide, {:ok, list}, caller) when is_list(list),
    do: Enum.map(list, &event_type(&1, caller))

  defp then_types(_action, _pattern, _caller), do: nil

  defp error_reason(:decide, {:error, reason}) when is_atom(reason) and not is_nil(reason),
    do: to_string(reason)

  defp error_reason(_action, _pattern), do: nil
end
