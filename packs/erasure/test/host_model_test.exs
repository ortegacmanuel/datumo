defmodule Datumo.Erasure.HostModelTest do
  # The pack's scenarios, run in an app that brings it in.
  use Datumo.Model.Test, model: Host.Model
end

defmodule Datumo.Erasure.PackTest do
  use ExUnit.Case, async: false

  alias Datumo.Erasure.Rules
  alias Datumo.Model

  test "the app's model brings the pack's slices in, with its labels" do
    model = Host.Model.__datumo_model__()
    names = for {_, s} <- Model.all_slices(model), do: s.name

    for n <- [
          "Request erasure",
          "Extend erasure deadline",
          "Refuse erasure",
          "Erasures to do",
          "Erase",
          "Erasure record"
        ],
        do: assert("datumo.erasure/#{n}" in names)

    {_, request} =
      Enum.find(Model.all_slices(model), fn {_, s} ->
        s.name == "datumo.erasure/Request erasure"
      end)

    assert request.label == "Olvidar a la persona"
    assert request.access == :member
  end

  test "the rules: each purpose holding the subject's data, with its events and tag" do
    assert Rules.of(Host.Model.__datumo_model__(), :member_id) == [
             %{
               "purpose" => "account",
               "erase" => "on_request",
               "holders" => [%{"type" => "MemberRegistered", "tag" => "member"}]
             },
             %{
               "purpose" => "contracts",
               "retain" => [5, "years"],
               "from" => "signed_on",
               "ground" => "Commercial code: 5 years",
               "holders" => [%{"type" => "ContractSigned", "tag" => "member"}]
             }
           ]
  end

  test "datumo.check: nothing to say of a right line; a subject no field has is named" do
    model = Host.Model.__datumo_model__()
    assert Datumo.Pack.problems(model) == []

    [use] = model.packs
    wrong = %{model | packs: [%{use | settings: %{subject: :user_id}}]}

    assert Datumo.Pack.problems(wrong) == [
             "pack datumo.erasure: no personal field of the model has `subject: :user_id`"
           ]
  end
end

defmodule Datumo.Erasure.CheckTest do
  use ExUnit.Case, async: false

  test "datumo.check has nothing to say of the app" do
    {problems, not_checked} = Datumo.Gen.Status.check(Host.Model.__datumo_model__())
    assert Enum.filter(problems, &(&1 =~ "datumo.erasure")) == []
    refute Enum.any?(not_checked, &String.starts_with?(&1, "datumo.erasure/"))
  end
end

defmodule Datumo.Erasure.VersionsTest do
  use ExUnit.Case, async: true

  defp names(model),
    do: for({_, s} <- Datumo.Model.all_slices(model.__datumo_model__()), do: s.name)

  test "version 2 is version 1 and the restriction; version 1 doesn't change" do
    v1 = names(Datumo.Erasure.Model.V1)
    v2 = names(Datumo.Erasure.Model.V2)
    refute "Restrict" in v1
    assert v2 -- v1 == ["Restrictions to apply", "Restrict"]
    assert v1 -- v2 == []
  end
end
