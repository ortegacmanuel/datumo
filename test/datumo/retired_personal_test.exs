defmodule Datumo.RetiredPersonalTest do
  use ExUnit.Case, async: true

  alias Datumo.{Freeze, Model}
  alias Datumo.Personal.Test.LookupModel

  defp compile(body) do
    name = "Datumo.RetiredPersonalTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Personal.Test, as: T, warn: false

        personal_purposes do
          purpose :account, erase: :on_request
        end

        chapter "Accounts" do
          event "AccountOpened",
            fields: [account_id: :string, email: :string, age: :integer],
            tags: [:account_id],
            personal: [email: [subject: :account_id, purpose: :account, unique: true]]
        end

        #{body}
      end
      """)

    module.__datumo_model__()
  end

  defp problems(body), do: assert_raise(CompileError, fn -> compile(body) end).description

  @lock %{
    "UserRegistered" => %{
      fields: ["born_on", "email", "name", "user_id"],
      tags: %{"user" => ["user_id"]},
      frozen: "2026-11-01"
    },
    "PlanApproved" => %{
      fields: ["approved_by", "plan_id"],
      tags: %{"plan" => ["plan_id"]},
      frozen: "2026-11-01"
    }
  }

  test "a retired event's personal fields join the model's, a struct's and a type string's" do
    model = LookupModel.__datumo_model__()
    personal = Model.personal(model)

    assert Keyword.keys(personal["UserRegistered"]) == [:name, :email]
    assert personal["PlanApproved"][:approved_by].subject == {:account_id, :email}

    # Not adopted yet: the freeze check says what to do, for both.
    breaches = Freeze.breaches(Freeze.contracts(model), @lock)
    assert [{"PlanApproved", plan}, {"UserRegistered", _}] = breaches
    assert plan =~ ":approved_by is now personal"
    assert plan =~ "--adopt-personal"

    # Its JSON carries the shape and the subject found by the value.
    back = Model.from_map(Model.to_map(model))
    assert Model.personal(back) == personal
  end

  test "a type string's declared shape is checked against the lock" do
    model = LookupModel.__datumo_model__()
    lock = put_in(@lock["PlanApproved"][:fields], ["approved_by", "note", "plan_id"])
    breaches = Map.new(Freeze.breaches(Freeze.contracts(model), lock))
    assert breaches["PlanApproved"] =~ "note"
  end

  test "adopted, the freeze check takes them; each moved field stays personal" do
    adopted = """
    retired "PlanApproved",
      because: :dropped,
      fields: [plan_id: :string, approved_by: :string],
      tags: [:plan_id],
      personal: [approved_by: [subject: {:account_id, :email}, purpose: :account]]

    personal_adopted "PlanApproved", on: ~D[2026-12-20], fields: [:approved_by]
    """

    model = compile(adopted)
    assert Freeze.breaches(Freeze.contracts(model), Map.take(@lock, ["PlanApproved"])) == []

    assert [%{type: "PlanApproved", fields: [:approved_by]}] = model.personal_adopted
    assert Model.from_map(Model.to_map(model)).personal_adopted == model.personal_adopted

    plain = """
    retired "PlanApproved",
      because: :dropped,
      fields: [plan_id: :string, approved_by: :string, note: :string],
      tags: [:plan_id],
      personal: [note: [subject: {:account_id, :email}, purpose: :account]]

    personal_adopted "PlanApproved", on: ~D[2026-12-20], fields: [:approved_by]
    """

    assert problems(plain) =~
             ~s(personal_adopted "PlanApproved": approved_by moved into the vault, so it stays personal)
  end

  test "a type string says its fields and tags; a struct is checked against its derive" do
    assert problems(
             ~s(retired "X", because: :dropped, personal: [a: [subject: :b, purpose: :account]])
           ) =~
             ~s(retired "X": a type string's shape needs its `fields:`)

    assert problems("""
           retired "X", because: :dropped, fields: [a: :string, b: :string],
             personal: [a: [subject: :b, purpose: :account]]
           """) =~ "needs its `tags:`"

    # The struct's derive lists name and email personal.
    assert problems("""
           retired T.UserRegistered, because: :fields,
             fields: [user_id: :string, name: :string, email: :string, born_on: :date],
             personal: [email: [subject: :user_id, purpose: :account]]
           """) =~ "personal"
  end

  test "a subject found by the value: a unique field the model declares, on a string" do
    assert problems("""
           retired "X", because: :dropped, fields: [x_id: :string, by: :string], tags: [:x_id],
             personal: [by: [subject: {:account_id, :phone}, purpose: :account]]
           """) =~ "no event declares phone unique for account_id"

    assert problems("""
           retired "X", because: :dropped, fields: [x_id: :string, by: :integer], tags: [:x_id],
             personal: [by: [subject: {:account_id, :email}, purpose: :account, forgotten: 0]]
           """) =~ "needs a :string field"

    assert problems("""
           retired "X", because: :dropped, fields: [x_id: :string, by: :string], tags: [:x_id],
             personal: [by: [subject: {:account_id, :email}, purpose: :account, unique: true]]
           """) =~ "can't be `unique:` itself"
  end

  test "a retired slice that produces the event says its shape there, once" do
    assert problems("""
           chapter "Old" do
             state_change "Note" do
               status :retired, since: ~D[2026-12-01]
               produces T.NoDerive
             end
           end

           retired T.NoDerive, because: :dropped, fields: [user_id: :string, email: :string]
           """) =~ ~s(the retired slice "Note" produces it; say its fields there)
  end

  test "a type string's contract has no module: the freeze check doesn't call one" do
    model = compile(~s(retired "Gone", because: :dropped))
    assert Freeze.contracts(model)["Gone"] == %{fields: nil, tags: nil}
  end
end
