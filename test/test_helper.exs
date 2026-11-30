# Datumo's own tests run against a real FACT store, created fresh in the
# system's temp dir for each run and deleted afterwards.
defmodule Datumo.Test do
  @moduledoc false

  def db, do: :persistent_term.get({__MODULE__, :db})

  def start do
    name = "datumo_test_#{System.unique_integer([:positive])}"
    path = Path.join(System.tmp_dir!(), name)
    Mix.Task.run("fact.create", ["--path", path, "--name", name, "--quiet"])
    {:ok, db} = Fact.open(path)
    :persistent_term.put({__MODULE__, :db}, db)
    ExUnit.after_suite(fn _ -> File.rm_rf!(path) end)
  end
end

Datumo.Test.start()
ExUnit.start(capture_log: true)
