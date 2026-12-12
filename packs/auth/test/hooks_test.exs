defmodule Datumo.Auth.HooksTest do
  use ExUnit.Case, async: false

  @secret String.duplicate("s", 32)

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Host, :store}, inner)

    start_supervised!(
      {Datumo.App,
       model: Host.Model,
       store: inner,
       personal: [vault: {Datumo.Vault.Memory, []}, secret: @secret]}
    )

    :ok
  end

  test "the app's may_register? refuses a registration its access let through" do
    # An admin whose roles say otherwise when audited: the hook has the last word.
    actor = %{account_id: "x", roles: ["admin"], key_id: nil}

    assert {:ok, _} =
             Host.Model.execute(
               "datumo.auth/Register account",
               %{email: "ana@example.com", password: "correct horse battery staple"},
               actor
             )

    defmodule Refusing do
      def may_register?(_by, _email), do: false
      def weak_password?(_p, _e), do: false
    end

    Datumo.Pack.register(%{
      Host.Model.__datumo_model__()
      | packs: for(u <- Host.Model.__datumo_model__().packs, do: %{u | hooks: Refusing})
    })

    assert {:error, %Ecto.Changeset{errors: [email: {"may not be registered by this caller", _}]}} =
             Datumo.Entry.execute(
               Host.Model.__datumo_model__(),
               {Datumo.Store.Personal, Host.Model},
               Datumo.Auth.Identity,
               "datumo.auth/Register account",
               %{email: "bea@example.com", password: "correct horse battery staple"},
               actor
             )
  after
    Datumo.Pack.register(Host.Model)
  end
end
