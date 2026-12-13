defmodule Datumo.PersonalAdoptionTest do
  use ExUnit.Case, async: true

  alias Datumo.Freeze

  defp compile(adopted) do
    name = "Datumo.PersonalAdoptionTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Personal.Test, as: T, warn: false

        personal_purposes do
          purpose :account, erase: :on_request
        end

        #{adopted}

        chapter "Accounts" do
          state_change "Register" do
            command T.Register
            decider T.Decider

            event T.UserRegistered,
              fields: [user_id: :string, name: :string, email: :string, born_on: :date],
              tags: [:user_id],
              personal: [
                name: [subject: :user_id, purpose: :account],
                email: [subject: :user_id, purpose: :account]
              ]
          end
        end
      end
      """)

    module.__datumo_model__()
  end

  defp problems(adopted),
    do: assert_raise(CompileError, fn -> compile(adopted) end).description

  # Deployed before its fields were personal, with a tag on the email.
  @lock %{
    "UserRegistered" => %{
      fields: ["born_on", "email", "name", "user_id"],
      tags: %{"email" => ["email"], "user" => ["user_id"]},
      frozen: "2026-11-01"
    }
  }

  test "a deployed type can't gain personal fields, or drop their tags, unless adopted" do
    plain = compile("")
    assert [{"UserRegistered", message}] = Freeze.breaches(Freeze.contracts(plain), @lock)
    assert message =~ ~s{:email, :name is now personal (its tag "email" goes)}
    assert message =~ "--adopt-personal"

    adopted = compile(~s(personal_adopted "UserRegistered", on: ~D[2026-12-20]))

    assert adopted.personal_adopted == [
             %{type: "UserRegistered", on: ~D[2026-12-20], fields: nil}
           ]

    assert Freeze.breaches(Freeze.contracts(adopted), @lock) == []

    # Its JSON carries it.
    assert Datumo.Model.from_map(Datumo.Model.to_map(adopted)).personal_adopted ==
             adopted.personal_adopted
  end

  test "a personal field never goes back to plain; a lock without personal had none" do
    lock = put_in(@lock["UserRegistered"][:personal], ["email", "name", "phone"])
    lock = put_in(lock["UserRegistered"][:tags], %{"user" => ["user_id"]})
    model = compile(~s(personal_adopted "UserRegistered", on: ~D[2026-12-20]))

    assert [{"UserRegistered", message}] = Freeze.breaches(Freeze.contracts(model), lock)
    assert message =~ "field :phone no longer personal"
  end

  test "freeze records the personal fields of a type it freezes" do
    model = compile("")
    {lock, ["UserRegistered"]} = Freeze.freeze(%{}, Freeze.contracts(model), ~D[2026-12-20])
    assert lock["UserRegistered"].personal == ["email", "name"]

    path = Path.join(System.tmp_dir!(), "lock_#{System.unique_integer([:positive])}.json")
    Freeze.write(path, lock)
    assert Freeze.read(path) == lock
    File.rm!(path)
  end

  test "personal_adopted names a type with personal fields, once, with a date" do
    assert problems(~s(personal_adopted "Nope", on: ~D[2026-12-20])) =~
             ~s(personal_adopted "Nope": the model declares no personal field of it)

    assert problems(~s(personal_adopted "UserRegistered", on: "today")) =~
             "`on:` is the date of the copy"

    assert problems("""
           personal_adopted "UserRegistered", on: ~D[2026-12-20]
           personal_adopted "UserRegistered", on: ~D[2026-12-21]
           """) =~ "is declared twice"
  end

  test "unadopted: the deployed types that became personal, events or not" do
    assert Freeze.unadopted(Freeze.contracts(compile("")), @lock) == ["UserRegistered"]

    adopted = compile(~s(personal_adopted "UserRegistered", on: ~D[2026-12-20]))
    assert Freeze.unadopted(Freeze.contracts(adopted), @lock) == []

    # Not deployed: new, nothing to adopt.
    assert Freeze.unadopted(Freeze.contracts(compile("")), %{}) == []

    # Deployed already personal: nothing gained.
    lock = put_in(@lock["UserRegistered"][:personal], ["email", "name"])
    assert Freeze.unadopted(Freeze.contracts(compile("")), lock) == []
  end
end
