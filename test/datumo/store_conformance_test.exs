defmodule Datumo.StoreConformanceTest.Fact do
  # The contract, on FACT.
  use ExUnit.Case, async: true
  use Datumo.Store.Conformance, name: "fact", store: Datumo.Test.db()
end

defmodule Datumo.StoreConformanceTest.Memory do
  # The contract, in memory.
  use ExUnit.Case, async: true

  use Datumo.Store.Conformance,
    name: "memory",
    store: elem(Datumo.Store.Memory.start_link(), 1)
end
