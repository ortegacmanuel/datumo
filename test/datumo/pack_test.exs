defmodule Datumo.PackTest do
  # Compiles host models into the VM: not async.
  use ExUnit.Case, async: false

  alias Datumo.Model
  alias Datumo.Pack

  defp slice!(model, name) do
    {_, s} =
      Enum.find(Model.all_slices(model), fn {_, s} -> s.name == name end) || flunk("no #{name}")

    s
  end

  defp compile(pack_line, body \\ "") do
    n = System.unique_integer([:positive])

    [{module, _}] =
      Code.compile_string("""
      defmodule Datumo.PackTest.Host#{n} do
        use Datumo.Model, name: "Host"
        #{pack_line}
        #{body}
      end
      """)

    module.__datumo_model__()
  end

  defp problems(pack_line, body \\ ""),
    do: assert_raise(CompileError, fn -> compile(pack_line, body) end).description

  @ok "pack Datumo.TestPack, version: 1, hooks: Datumo.PackTest.Hooks, subject: :member_id"

  describe "the entry point" do
    test "brings the pack's chapters in, named in its namespace, with the app's labels and access" do
      model = Datumo.PackTest.Model.__datumo_model__()

      request = slice!(model, "datumo.testpack/Request thing")
      assert request.label == "Pedir cosa"
      assert request.pack == %{name: "datumo.testpack", version: 1}
      assert request.access == :member
      assert request.command.label == "PedirCosa"

      assert [%{name: "datumo.testpack.ThingRequested", label: "Cosa pedida"} = e] =
               request.produces

      assert e.tags == ["datumo.testpack.subject"]

      things = slice!(model, "datumo.testpack/Things")
      assert things.access == nil

      chapter = Enum.find(model.chapters, &(&1.pack != nil))
      assert chapter.name == "datumo.testpack/Things"
      assert chapter.label == "Cosas"

      assert [%Pack.Use{name: "datumo.testpack", version: 1, hooks: Datumo.PackTest.Hooks} = use] =
               model.packs

      assert use.settings == %{subject: :member_id, deadline_days: 30}

      # The app's own slices read the pack's events.
      assert slice!(model, "Host things").reads == ["datumo.testpack.ThingRequested"]
    end

    test "a version brings its slices; except: leaves some out" do
      v2 = compile(String.replace(@ok, "version: 1", "version: 2"))
      assert slice!(v2, "datumo.testpack/Finish thing").pack.version == 2

      without = compile(@ok <> ~s(, except: ["Things"]))
      names = for {_, s} <- Model.all_slices(without), do: s.name
      assert "datumo.testpack/Request thing" in names
      refute "datumo.testpack/Things" in names
      assert hd(without.packs).except == ["Things"]
    end

    test "the app reads a pack's event by its type" do
      model =
        compile(@ok, """
        chapter "Host" do
          state_view "Count" do
            read_model Datumo.PackTest.HostThings
            reads "datumo.testpack.ThingRequested"
          end
        end
        """)

      assert slice!(model, "Count").reads == ["datumo.testpack.ThingRequested"]
    end

    test "what the line says is checked" do
      assert problems(
               "pack Datumo.TestPack, version: 3, hooks: Datumo.PackTest.Hooks, subject: :s"
             ) =~
               "pack datumo.testpack: `version:` is one of [1, 2], not 3"

      p = problems(@ok <> ~s(, colour: :red, deadline_days: "soon"))
      assert p =~ "unknown option `colour:`"
      assert p =~ ~s(pack option `deadline_days:` is :integer, not "soon")

      assert problems("pack Datumo.TestPack, version: 1, hooks: Datumo.PackTest.Hooks") =~
               "pack option `subject:` is required"

      assert problems("pack Datumo.TestPack, version: 1, subject: :s") =~
               "`hooks:` names the module"

      assert problems(
               "pack Datumo.TestPack, version: 1, subject: :s, hooks: Datumo.PackTest.Nope"
             ) =~
               "the hooks module Datumo.PackTest.Nope doesn't exist"

      assert problems(
               "pack Datumo.TestPack, version: 1, subject: :s, hooks: Datumo.PackTest.HostThings"
             ) =~ "Datumo.PackTest.HostThings lacks the hook(s) allowed?/1"

      p =
        problems(@ok <> ~s(, except: ["Nope"], access: ["Nada": :x], labels: [Typo: "x"]))

      assert p =~ ~s(`except:` names no slice of it: "Nope")
      assert p =~ ~s(`access:` names no slice of it: "Nada")
      assert p =~ ~s(`labels:` names nothing of it: "Typo")

      assert problems("pack Datumo.PackTest.Hooks") =~ "isn't a pack (use Datumo.Pack)"
      assert problems(@ok <> "\n" <> @ok) =~ "two packs use the namespace datumo.testpack"
    end

    test "a pack's events and tags are in its namespace" do
      p = problems("pack Datumo.BadPack, version: 1")
      assert p =~ "pack datumo.badpack: the event Oops isn't in its namespace (datumo.badpack.…)"
      assert p =~ "Oops's tag subject isn't in its namespace"
    end

    test "a pack line inside a chapter is refused" do
      assert_raise ArgumentError, ~r/inside a chapter/, fn ->
        compile("", "chapter \"X\" do\n#{@ok}\nend")
      end
    end
  end

  describe "in the app" do
    test "the pack's scenarios run in the app's model" do
      model = Datumo.PackTest.Model.__datumo_model__()
      slice = slice!(model, "datumo.testpack/Request thing")

      for scenario <- slice.scenarios,
          do: assert({:ok, _} = Datumo.Model.Test.check(model, slice, scenario.name))
    end

    test "the JSON model carries the packs, their marks and the labels" do
      model = Datumo.PackTest.Model.__datumo_model__()
      map = Model.to_map(model)

      assert [%{"name" => "datumo.testpack", "version" => 1, "module" => "Datumo.TestPack"}] =
               map["packs"]

      back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()

      assert back.packs |> hd() |> Map.take([:name, :module, :version, :hooks]) ==
               model.packs |> hd() |> Map.take([:name, :module, :version, :hooks])

      request = slice!(back, "datumo.testpack/Request thing")
      assert request.label == "Pedir cosa"
      assert request.pack == %{name: "datumo.testpack", version: 1}
      assert hd(request.produces).label == "Cosa pedida"
    end

    test "datumo.check names the hooks still to write" do
      model =
        compile(String.replace(@ok, "Datumo.PackTest.Hooks", "Datumo.PackTest.UnwrittenHooks"))

      {problems, _} = Datumo.Gen.Status.check(model)

      assert Enum.any?(
               problems,
               &(&1 =~
                   "pack datumo.testpack: Datumo.PackTest.UnwrittenHooks.allowed?/1 isn't written")
             )

      {problems, not_checked} = Datumo.Gen.Status.check(Datumo.PackTest.Model.__datumo_model__())
      refute Enum.any?(problems, &(&1 =~ "pack "))
      refute Enum.any?(not_checked, &String.starts_with?(&1, "datumo.testpack/"))
    end

    test "registered, the pack reads its settings and calls the app's hooks" do
      :ok = Pack.register(Datumo.PackTest.Model)
      assert Pack.settings(Datumo.TestPack) == %{subject: :member_id, deadline_days: 30}
      assert Pack.hook(Datumo.TestPack, :allowed?, ["s1"]) == true
    end

    test "a served pack slice has a slug from its namespaced name" do
      slices = Datumo.Transport.slices(Datumo.PackTest.Model)
      assert Map.has_key?(slices, "datumo-testpack-request-thing")
    end
  end
end

defmodule Datumo.PackDiffTest do
  use ExUnit.Case, async: true

  test "validate doesn't ask the board for a pack's slices" do
    code = Datumo.PackTest.Model.__datumo_model__()
    reference = %{code | chapters: Enum.filter(code.chapters, &(&1.pack == nil)), packs: []}
    assert Datumo.Model.diff(code, reference) == []
  end
end
