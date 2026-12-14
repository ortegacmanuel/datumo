defmodule Datumo.Auth.WithdrawInvitation do
  @moduledoc """
  A pending invitation taken back, by its account: its link stops working,
  and the email is forgotten soon after ("Forget withdrawn invitation"), so
  the address is free again. Allowed to whoever may invite (`invite:`).
  """
  use Datumo.Command, generated: [:withdrawn_at]

  alias Datumo.Auth.AccountEvents

  embedded_schema do
    field :account_id, :string
    field :withdrawn_at, :string
  end

  def generated(actor), do: %{withdrawn_at: AccountEvents.now(), __actor__: actor}

  def changeset(params, generated) do
    {actor, generated} = Map.pop(generated, :__actor__)
    changeset = super(params, generated)

    if changeset.valid? and
         not Datumo.Auth.allowed?(actor, Datumo.Pack.settings(Datumo.Auth).invite),
       do: add_error(changeset, :account_id, "may not be withdrawn by this caller"),
       else: changeset
  end
end
