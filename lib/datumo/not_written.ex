defmodule Datumo.NotWritten do
  @moduledoc """
  Raised by a leaf the generators left for someone to write: the body of a
  decider's, a read model's or a processor's function (`mix datumo.gen.*`).
  `mix datumo.leaves` lists them; `mix datumo.done` fails while one is left.
  """
  defexception [:message]
end
