defmodule Datumo.ModelPersonalTest do
  use ExUnit.Case, async: true

  alias Datumo.Model
  alias Datumo.Personal.Test.UserRegistered

  defp compile(body, purposes \\ "purpose :account, erase: :on_request") do
    name = "Datumo.ModelPersonalTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Personal.Test, as: T, warn: false

        personal_purposes do
          #{purposes}
        end

        chapter "Accounts" do
          #{body}
        end
      end
      """)

    module.__datumo_model__()
  end

  defp problems(body, purposes \\ "purpose :account, erase: :on_request") do
    assert_raise(CompileError, fn -> compile(body, purposes) end).description
  end

  @fields "fields: [user_id: :string, name: :string, email: :string, born_on: :date]"

  @registered """
  event T.UserRegistered,
    #{@fields},
    tags: [:user_id],
    personal: [
      name: [subject: :user_id, purpose: :account],
      email: [subject: :user_id, purpose: :account, unique: true]
    ]
  """

  describe "personal: on an event" do
    test "says whose each field is, why it's kept and what it reads as once erased" do
      model = compile(@registered)

      assert [{"Accounts", event}] = Model.contract_events(model)

      assert event.personal == [
               name: %{subject: :user_id, purpose: :account, forgotten: "", unique: false},
               email: %{subject: :user_id, purpose: :account, forgotten: "", unique: true}
             ]

      assert %{"UserRegistered" => [name: _, email: %{unique: true}]} = Model.personal(model)
      assert [%Model.Purpose{name: :account, erase: :on_request}] = model.purposes
    end

    test "a tag can't come from a personal field" do
      message =
        problems("""
        event T.UserRegistered,
          #{@fields},
          tags: [:user_id, :email],
          personal: [email: [subject: :user_id, purpose: :account]]
        """)

      assert message =~ ~s|the tag "email" comes from the personal field email|
    end

    test "the subject is a field that isn't personal itself" do
      assert problems("""
             event "Registered",
               fields: [user_id: :string, email: :string],
               personal: [email: [subject: :id, purpose: :account]]
             """) =~ "the subject :id isn't a field"

      assert problems("""
             event "Registered",
               fields: [user_id: :string, email: :string],
               personal: [email: [subject: :email, purpose: :account]]
             """) =~ "the subject email is personal itself"
    end

    test "a non-string field says what it reads as once erased, in its type" do
      assert problems("""
             event "Registered",
               fields: [user_id: :string, born_on: :date],
               personal: [born_on: [subject: :user_id, purpose: :account]]
             """) =~ "a :date field says what it reads as once erased (`forgotten:`)"

      assert problems("""
             event "Registered",
               fields: [user_id: :string, age: :integer],
               personal: [age: [subject: :user_id, purpose: :account, forgotten: "?"]]
             """) =~ ~s|`forgotten:` "?" isn't a :integer|

      model =
        compile("""
        event "Registered",
          fields: [user_id: :string, born_on: :date],
          personal: [born_on: [subject: :user_id, purpose: :account, forgotten: nil]]
        """)

      assert [{_, %{personal: [born_on: %{forgotten: nil}]}}] = Model.contract_events(model)
    end

    test "only a string can be unique, and a purpose is declared" do
      assert problems("""
             event "Registered",
               fields: [user_id: :string, age: :integer],
               personal: [age: [subject: :user_id, purpose: :account, forgotten: 0, unique: true]]
             """) =~ "only a :string field can be `unique:`"

      assert problems("""
             event "Registered",
               fields: [user_id: :string, email: :string],
               personal: [email: [subject: :user_id, purpose: :marketing]]
             """) =~ "has the purpose :marketing, which `personal_purposes` doesn't declare"
    end

    test "needs fields, and names only fields" do
      assert problems(
               ~s|event "Registered", personal: [email: [subject: :id, purpose: :account]]|
             ) =~
               "needs the event's `fields:`"

      assert problems("""
             event "Registered",
               fields: [user_id: :string],
               personal: [email: [subject: :user_id, purpose: :account]]
             """) =~ "names email, not a field"
    end

    test "the struct's derive lists the same personal fields" do
      message =
        problems("""
        event T.NoDerive,
          fields: [user_id: :string, email: :string],
          tags: [:user_id],
          personal: [email: [subject: :user_id, purpose: :account]]
        """)

      assert message =~ "the personal fields of Datumo.Personal.Test.NoDerive differ"
      assert message =~ "personal: [:email]"
    end
  end

  describe "personal_purposes" do
    test "erase on request, or retain for a period from a date field" do
      model =
        compile(
          """
          event "Exported",
            fields: [buyer_id: :string, email: :string, exported_on: :date],
            personal: [email: [subject: :buyer_id, purpose: :eudr]]
          """,
          "purpose :eudr, retain: {5, :years}, from: :exported_on"
        )

      assert [%Model.Purpose{name: :eudr, retain: {5, :years}, from: :exported_on}] =
               model.purposes
    end

    test "a purpose says one rule; from names a date field of its events" do
      assert problems(@registered, "purpose :account, []") =~
               "says `erase: :on_request` or `retain: {n, unit}`"

      assert problems(@registered, "purpose :account, retain: {5, :decades}") =~
               "unit one of [:days, :months, :years]"

      assert problems(
               @registered,
               "purpose :account, retain: {5, :years}, from: :name"
             ) =~ "the purpose :account runs from name, which isn't a date field"
    end
  end

  test "a read model may read restricted values of declared purposes; the JSON keeps it" do
    view = fn purposes ->
      """
      state_change "Register" do
        command T.Register
        decider T.Decider
        #{@registered}
      end

      state_view "Email" do
        read_model T.Emails, reads_purposes: #{purposes}
        reads T.UserRegistered
      end
      """
    end

    model = compile(view.("[:account]"))
    {_, slice} = Enum.find(Model.all_slices(model), fn {_, s} -> s.name == "Email" end)
    assert slice.reads_purposes == [:account]
    assert slice.read_model.module == Datumo.Personal.Test.Emails

    back = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
    {_, slice} = Enum.find(Model.all_slices(back), fn {_, s} -> s.name == "Email" end)
    assert slice.reads_purposes == [:account]

    assert problems(view.("[:eudr]")) =~
             "Accounts / Email: `reads_purposes:` names :eudr, which `personal_purposes` doesn't declare"

    assert problems(view.(~s("account"))) =~ "`reads_purposes:` is a list of purposes (atoms)"
  end

  test "the JSON model carries personal fields and purposes, and comes back the same" do
    model = compile(@registered, "purpose :account, retain: {30, :days}, from: :born_on")
    map = Model.to_map(model)

    assert map["purposes"] == [
             %{"name" => "account", "retain" => [30, "days"], "from" => "born_on"}
           ]

    [%{"events" => [event]}] = map["chapters"]

    assert %{"field" => "email", "unique" => true, "forgotten" => ""} =
             Enum.at(event["personal"], 1)

    back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
    assert back.purposes == model.purposes
    assert [{_, %{personal: personal}}] = Model.contract_events(back)
    assert personal == hd(Model.contract_events(model)) |> elem(1) |> Map.get(:personal)
  end

  test "diff compares which fields are personal, not whose or why" do
    model = compile(@registered)
    reference = compile(@registered)
    assert Model.diff(model, reference) == []

    [{_, event}] = Model.contract_events(reference)
    only_email = %{event | personal: Enum.take(event.personal, -1)}

    reference = %{
      reference
      | chapters: [%{hd(reference.chapters) | events: [only_email]}]
    }

    assert [{"(contract)", message}] = Model.diff(model, reference)
    assert message =~ "personal [:email, :name] in the model, [:email] in the reference"
  end

  test "inspect leaves the personal fields out" do
    event = %UserRegistered{user_id: "u1", name: "Ana", email: "ana@example.com"}
    printed = inspect(event)

    assert printed =~ ~s|user_id: "u1"|
    refute printed =~ "Ana"
    refute printed =~ "ana@example.com"
    assert Datumo.Event.to_event(event).data.email == "ana@example.com"
  end
end
