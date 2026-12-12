defmodule Datumo.ProcessorTest do
  # The automation runtime on the jobs app (test/support/jobs.ex), over the
  # memory store: what wakes it, what it runs, what it doesn't run twice.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Datumo.Jobs
  alias Datumo.Processor

  setup do
    :persistent_term.put({Jobs.Worker, :test}, self())
    :persistent_term.put({Jobs.Worker, :sleep}, 0)

    on_exit(fn ->
      :persistent_term.erase({Jobs.Worker, :test})
      :persistent_term.erase({Jobs.Worker, :sleep})
    end)

    {:ok, store} = Datumo.Store.Memory.start_link()
    %{store: store}
  end

  defp request(store, id, fail \\ false) do
    {:ok, cmd} = Jobs.RequestJob.new(%{job_id: id, fail: fail})
    {:ok, _} = Datumo.Decide.execute(store, Jobs.RequestDecider, cmd)
  end

  defp to_do(store), do: Datumo.StateView.read(store, Jobs.JobsToDo, nil)

  test "the model's automations that use Datumo.Processor, with their to-do view" do
    assert [automation] = Datumo.App.automations(Jobs.Model)

    assert automation == %{
             name: "Do job",
             processor: Jobs.Worker,
             decider: Jobs.DoneDecider,
             read_model: Jobs.JobsToDo,
             reads_purposes: [],
             reads: ["JobRequested", "JobDone"],
             model: Jobs.Model.__datumo_model__()
           }
  end

  test "run_once/2 works every row and decides its command", %{store: store} do
    request(store, "j1")
    request(store, "j2", true)
    [automation] = Datumo.App.automations(Jobs.Model)

    assert Processor.run_once(automation, store) == [{"j1", :ok}, {"j2", {:error, :boom}}]
    assert [%{job_id: "j2"}] = to_do(store)
  end

  test "a row already decided is refused by the decider", %{store: store} do
    request(store, "j1")
    [automation] = Datumo.App.automations(Jobs.Model)
    {:ok, _} = Datumo.Decide.execute(store, Jobs.DoneDecider, %Jobs.MarkDone{job_id: "j1"})

    {:ok, _} =
      Datumo.Store.append(
        store,
        [%{type: "JobRequested", data: %{job_id: "j1"}, tags: ["job:j1"]}],
        {:none, 0}
      )

    assert [{"j1", {:error, :already_done}}] = Processor.run_once(automation, store)
  end

  test "wakes when an event its view reads is appended", %{store: store} do
    start_supervised!({Datumo.App, model: Jobs.Model, store: store})

    request(store, "j1")
    assert_receive {:worked, "j1"}, 1_000
    request(store, "j2")
    assert_receive {:worked, "j2"}, 1_000

    wait_until(fn -> to_do(store) == [] end)
    refute_receive {:worked, _}, 100
  end

  test "works what was pending when it started", %{store: store} do
    request(store, "j1")
    start_supervised!({Datumo.App, model: Jobs.Model, store: fn -> store end})
    assert_receive {:worked, "j1"}, 1_000
  end

  test "never runs the same row twice at the same time", %{store: store} do
    :persistent_term.put({Jobs.Worker, :sleep}, 150)
    start_supervised!({Datumo.App, model: Jobs.Model, store: store})

    request(store, "j1")
    # More events while j1 runs: each wakes a pass, none starts j1 again.
    request(store, "j2")
    request(store, "j3")

    for id <- ~w(j1 j2 j3), do: assert_receive({:worked, ^id}, 1_000)
    wait_until(fn -> to_do(store) == [] end)
    refute_receive {:worked, _}, 200
  end

  test "a failed row waits, is tried again later, and is logged once", %{store: store} do
    log =
      capture_log(fn ->
        start_supervised!(
          {Datumo.App, model: Jobs.Model, store: store, config: %{"Do job" => [sweep: 100]}}
        )

        request(store, "bad", true)
        assert_receive {:worked, "bad"}, 1_000

        # Other events wake the processor; the failed row isn't retried yet.
        request(store, "j1")
        assert_receive {:worked, "j1"}, 1_000
        refute_receive {:worked, "bad"}, 50

        # A sweep later it's tried again, and it fails the same way: not logged again.
        assert_receive {:worked, "bad"}, 1_000
        assert_receive {:worked, "bad"}, 1_000
      end)

    assert length(Regex.scan(~r/the row "bad" failed: :boom/, log)) == 1
  end

  describe "giving up" do
    defp start(store, settings),
      do:
        start_supervised!(
          {Datumo.App, model: Jobs.Model, store: store, config: %{"Do job" => settings}}
        )

    defp times(n, timeout) do
      for _ <- 1..n do
        assert_receive {:worked, "bad"}, timeout
        System.monotonic_time(:millisecond)
      end
    end

    test "each try waits twice as long as the last", %{store: store} do
      capture_log(fn ->
        start(store, sweep: 50, max_attempts: :infinity)
        request(store, "bad", true)
        [t0, t1, t2, t3] = times(4, 2_000)

        # Ready after 50, 100 and 200 ms; started at the first pass after that.
        assert t1 - t0 >= 50
        assert t2 - t1 >= 100
        assert t3 - t2 >= 200
      end)
    end

    test "never longer than :max_backoff", %{store: store} do
      capture_log(fn ->
        start(store, sweep: 20, max_backoff: 40, max_attempts: :infinity)
        request(store, "bad", true)
        [t0 | _] = ts = times(8, 1_000)
        assert List.last(ts) - t0 < 7 * 40 + 7 * 20 + 200
      end)
    end

    test "after :max_attempts the row is parked, logged, and not tried again", %{store: store} do
      log =
        capture_log(fn ->
          start(store, sweep: 20, max_attempts: 3)
          request(store, "bad", true)
          times(3, 1_000)
          refute_receive {:worked, "bad"}, 300

          assert Processor.parked(Jobs.Worker) == [%{key: "bad", reason: :boom, attempts: 3}]
          # Still in the to-do view: nothing is lost.
          assert [%{job_id: "bad"}] = to_do(store)

          # The other rows go on.
          request(store, "j1")
          assert_receive {:worked, "j1"}, 1_000
        end)

      assert log =~ ~s(gave up on the row "bad" after 3 attempts: :boom)
    end

    test "retry/2 tries a parked row again, from its first attempt", %{store: store} do
      capture_log(fn ->
        start(store, sweep: 20, max_attempts: 2)
        request(store, "bad", true)
        times(2, 1_000)
        refute_receive {:worked, "bad"}, 200
        assert [%{attempts: 2}] = Processor.parked(Jobs.Worker)

        assert Processor.retry(Jobs.Worker, "bad") == :ok
        assert Processor.parked(Jobs.Worker) == []
        times(2, 1_000)
        refute_receive {:worked, "bad"}, 200
        assert [%{attempts: 2}] = Processor.parked(Jobs.Worker)
      end)
    end
  end

  test "on FACT: wakes on an append and decides the row" do
    # The only test here on the shared FACT store, so the jobs view sees only
    # its own rows.
    db = Datumo.Test.db()
    start_supervised!({Datumo.App, model: Jobs.Model, store: db})

    request(db, "fact1")
    assert_receive {:worked, "fact1"}, 2_000
    wait_until(fn -> to_do(db) == [] end)
  end

  describe "pass/0 and work/2" do
    setup do
      :persistent_term.put({Jobs.Batcher, :passes}, 0)
      on_exit(fn -> :persistent_term.erase({Jobs.Batcher, :passes}) end)
      [automation] = Datumo.App.automations(Jobs.BatchModel)
      %{automation: automation}
    end

    test "run_once/2: pass/0 once, its value to every row", %{store: store, automation: a} do
      for id <- ~w(j1 j2 j3), do: request(store, id)

      assert Processor.run_once(a, store) == [{"j1", :ok}, {"j2", :ok}, {"j3", :ok}]
      assert :persistent_term.get({Jobs.Batcher, :passes}) == 1

      for id <- ~w(j1 j2 j3), do: assert_received({:worked, ^id, {:pass, 1}})
      assert to_do(store) == []
    end

    test "nothing to do, no pass/0", %{store: store, automation: a} do
      assert Processor.run_once(a, store) == []
      assert :persistent_term.get({Jobs.Batcher, :passes}) == 0
    end

    test "one row at a time, one value for the whole queue", %{store: store, automation: a} do
      for id <- ~w(j1 j2 j3), do: request(store, id)

      start_supervised!(
        {Processor, automation: a, store: store, max_in_flight: 1, sweep: :timer.hours(1)}
      )

      for id <- ~w(j1 j2 j3), do: assert_receive({:worked, ^id, {:pass, 1}}, 1_000)
      assert :persistent_term.get({Jobs.Batcher, :passes}) == 1
    end

    test "idle again, the next row gets a new value", %{store: store, automation: a} do
      request(store, "j1")

      start_supervised!(
        {Processor, automation: a, store: store, max_in_flight: 1, sweep: :timer.hours(1)}
      )

      assert_receive {:worked, "j1", {:pass, 1}}, 1_000
      Process.sleep(50)
      request(store, "j2")
      assert_receive {:worked, "j2", {:pass, 2}}, 1_000
    end

    test "a processor must say work/1, or pass/0 with work/2" do
      for {body, message} <- [
            {"def work(_row), do: :ok\n def work(_row, _pass), do: :ok",
             "both work/1 and work/2"},
            {"", "needs work/1"},
            {"def work(_row, _pass), do: :ok", "but not pass/0"},
            {"def pass, do: :x\n def work(_row), do: :ok", "only work/2 receives it"}
          ] do
        code = """
        defmodule Datumo.ProcessorTest.Bad#{System.unique_integer([:positive])} do
          use Datumo.Processor
          #{body}
        end
        """

        error = assert_raise CompileError, fn -> Code.compile_string(code) end
        assert Exception.message(error) =~ message
      end
    end
  end

  test "start?: false starts nothing", %{store: store} do
    start_supervised!({Datumo.App, model: Jobs.Model, store: store, start?: false})
    request(store, "j1")
    refute_receive {:worked, _}, 150
  end

  defp wait_until(fun, attempts \\ 100) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition not met in time")
      true -> Process.sleep(10) && wait_until(fun, attempts - 1)
    end
  end
end
