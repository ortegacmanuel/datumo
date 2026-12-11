defmodule Golden.Slices.RemindLoans.Processor do
  use Datumo.Processor

  @impl true
  def work(_row),
    do: raise(Datumo.NotWritten, "Remind loans: work/1, the command for one row of Loans")
end
