defmodule Datumo.AvailableServerTest do
  # Not async: the servers are named after the model.
  use ExUnit.Case, async: false

  alias Datumo.AvailableTest.{CourseOpened, Model}

  @on [enabled: true]
  @ana %{role: :student, id: "ana"}
  @tea %{role: :teacher, id: "tea"}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Datumo.AvailableTest.Store, :shared}, store)
    on_exit(fn -> :persistent_term.erase({Datumo.AvailableTest.Store, :shared}) end)
    for child <- Datumo.Available.children(Model, @on), do: start_supervised!(child)
    {:ok, store: store}
  end

  # The servers read the store the model names: this test's.
  defp open(store, course) do
    event = Datumo.Event.to_event(%CourseOpened{course_id: course})
    {:ok, _} = Datumo.Store.append(store, [event], {:none, 0})
  end

  defp status(list, title), do: Enum.find(list, &(&1.title == title)).status

  defp watch(actor, opts \\ []),
    do: Datumo.Available.watch(Model, actor, [config: @on, quiet: 10, idle: 50] ++ opts)

  defp server(actor) do
    [{pid, _}] = Registry.lookup(Datumo.Available.registry(Model), actor)
    pid
  end

  test "watching: the list now, then each time it changes", %{store: store} do
    {:ok, list} = watch(@ana)
    assert status(list, "Leave all courses") == :refused

    open(store, "c1")
    # The student's list reads CourseOpened, but it doesn't change: nothing
    # to say.
    refute_receive {:datumo_available, _}, 100

    {:ok, _} = Model.execute("Enrol", %{"course_id" => "c1"}, @ana)
    assert_receive {:datumo_available, list}, 1_000
    assert status(list, "Leave all courses") == :available
  end

  test "one server per actor, whoever watches; it stops after its last watcher" do
    me = self()

    watchers =
      for _ <- 1..2 do
        spawn(fn ->
          send(
            me,
            {:watched,
             try do
               watch(@ana)
             catch
               k, e -> {k, e, __STACKTRACE__}
             end}
          )

          receive do: (:stop -> :ok)
        end)
      end

    assert_receive {:watched, a}, 2_000
    assert_receive {:watched, b}, 2_000
    assert {{:ok, _}, {:ok, _}} = {a, b}
    pid = server(@ana)

    spawn(fn -> send(me, {:other, watch(@tea), server(@tea)}) end)
    assert_receive {:other, {:ok, _}, other}
    refute other == pid

    ref = Process.monitor(pid)
    send(hd(watchers), :stop)
    refute_receive {:DOWN, ^ref, _, _, _}, 150
    send(List.last(watchers), :stop)
    assert_receive {:DOWN, ^ref, _, _, :normal}, 1_000
  end

  test "a burst of events gives one recompute", %{store: store} do
    me = self()
    id = make_ref()

    :telemetry.attach(
      inspect(id),
      [:datumo, :available, :recompute],
      fn _, measurements, meta, _ -> send(me, {id, measurements, meta}) end,
      nil
    )

    try do
      open(store, "c1")
      {:ok, _} = watch(@ana, quiet: 100)
      assert_receive {^id, %{actions: 1, folds: 1}, %{types: types}}, 1_000
      assert MapSet.member?(types, "StudentEnrolled")

      for course <- ["c1"], do: {:ok, _} = Model.execute("Enrol", %{"course_id" => course}, @ana)
      {:ok, _} = Model.execute("Leave all courses", %{}, @ana)
      assert_receive {^id, _, _}, 1_000
      refute_receive {^id, _, _}, 300
    after
      :telemetry.detach(inspect(id))
    end
  end

  test "off, or not started" do
    assert Datumo.Available.watch(Model, @ana, config: [enabled: false]) == {:error, :disabled}
    stop_supervised!(Datumo.Available.supervisor(Model))
    assert watch(@ana) == {:error, :not_started}
  end
end
