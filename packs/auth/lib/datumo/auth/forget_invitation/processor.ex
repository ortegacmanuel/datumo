defmodule Datumo.Auth.ForgetInvitation.Processor do
  @moduledoc """
  For each withdrawn invitation, forgets the pending account's email
  (`Datumo.Store.Personal.erase/3`, for the purpose `:account`: written in
  the erasure ledger first when the app has one), which frees the address,
  then records it. A failure is tried again later.
  """
  use Datumo.Processor

  alias Datumo.Auth.ForgetInvitation

  @impl true
  def key(row), do: row.invitation_id

  @impl true
  def work(%{account_id: id, invitation_id: invitation}) do
    model = Datumo.Pack.app_model(Datumo.Auth)

    with :ok <- Datumo.Store.Personal.erase(model, id, :account) do
      ForgetInvitation.new(
        %{account_id: id, invitation_id: invitation},
        %{forgotten_at: Datumo.Auth.AccountEvents.now()}
      )
    end
  end
end
