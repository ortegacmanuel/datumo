defmodule Golden.Slices.RemindLoans.SendReminder do
  use Datumo.Command

  embedded_schema do
    field :loan_id, :string
  end
end
