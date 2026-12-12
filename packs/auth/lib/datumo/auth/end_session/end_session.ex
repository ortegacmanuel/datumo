defmodule Datumo.Auth.EndSession do
  @moduledoc "Sign-out: the session of the token sent ends. The event keeps its fingerprint."
  use Datumo.Command, generated: [:fingerprint, :ended_at, :rule], optional: [:token]

  alias Datumo.Auth.{AccountEvents, Session, Token}

  embedded_schema do
    field :token, :string, redact: true
    field :fingerprint, :string
    field :ended_at, :string
    field :rule, :map
  end

  def generated(_actor), do: %{ended_at: AccountEvents.now(), rule: Session.rule()}

  def changeset(params, generated),
    do:
      super(
        params,
        Map.put(generated, :fingerprint, Token.fingerprint(AccountEvents.param(params, :token)))
      )
end
