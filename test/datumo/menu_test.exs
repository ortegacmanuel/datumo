defmodule Datumo.MenuTest.Announce do
  use Datumo.Command

  embedded_schema do
    field(:title, :string)
  end
end

defmodule Datumo.MenuTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{roles: roles}, access), do: access in roles
  def allowed?(_actor, _access), do: false
  @impl true
  def audit(_actor), do: %{}
  @impl true
  def identify(_conn), do: nil
end

defmodule Datumo.MenuTest.Model do
  use Datumo.Model, name: "Menu", identity: Datumo.MenuTest.Identity

  alias Datumo.EntryTest
  alias Datumo.Lending

  produced_elsewhere [Lending.BookAdded]

  actors do
    actor :member, "Member", lanes: ["Member"]

    actor :librarian, "Librarian",
      lanes: ["Librarian", "Desk"],
      home: [views: ["Shelf's books", "My loans"], actions: ["Announce"]]

    actor :public, "Visitor"
  end

  chapter "Lending" do
    state_change "Borrow book" do
      command EntryTest.Borrow
      decider EntryTest.Decider
      produces Lending.BookLent
      access :member
    end

    state_change "Announce" do
      command Datumo.MenuTest.Announce
      decider EntryTest.Decider
      produces Lending.BookLent
      access :librarian
    end

    # Anyone may: on the public home, not on a signed-in default home.
    state_change "Suggest a book" do
      command Datumo.MenuTest.Announce, name: "Suggest"
      decider EntryTest.Decider
      produces Lending.BookLent
      access :public
    end

    state_view "My loans" do
      read_model EntryTest.MyLoans
      reads [Lending.BookLent]
      access :member
    end

    state_view "Loan" do
      read_model EntryTest.Loan
      reads [Lending.BookLent]
      access :member
    end

    state_view "Shelf's books" do
      read_model EntryTest.Shelf
      reads [Lending.BookAdded]
      access :public
    end
  end
end

defmodule Datumo.MenuTest do
  use ExUnit.Case, async: true

  alias Datumo.MenuTest.Model

  @ana %{member_id: "ana", roles: [:member]}
  @lia %{member_id: "lia", roles: [:librarian]}
  @both %{member_id: "bo", roles: [:librarian, :member]}

  test "the actors, as declared" do
    assert [%{name: :member, label: "Member", lanes: ["Member"], home: nil}, librarian, _] =
             Model.actors()

    assert librarian.home == %{views: ["Shelf's books", "My loans"], actions: ["Announce"]}
  end

  # "Shelf's books" reads its args from the caller (`args/1`), so no default
  # home shows it; "Loan" needs a loan; "Borrow book" a book; "Suggest a
  # book" is anyone's, for the public home.
  test "an actor's default home: its views needing nothing, its changes about no one thing" do
    assert Model.menu(@ana) == %{
             actor: :member,
             label: "Member",
             views: ["My loans"],
             actions: [],
             homes: [:member]
           }
  end

  # The librarian's `home:` (before 0.7.90) is the home page's choice now:
  # where it starts is derived, the same on every transport.
  test "a declared home: no longer the start" do
    assert %{actor: :librarian, views: [], actions: ["Announce"]} = Model.menu(@lia)
  end

  test "several actors: the first declared, the others to switch to" do
    assert %{actor: :member, homes: [:member, :librarian]} = Model.menu(@both)

    assert %{actor: :librarian, views: [], actions: ["Announce"]} =
             Model.menu(@both, as: :librarian)

    assert %{actor: :member} = Model.menu(@both, as: :nobody_it_is)
  end

  test "the start's order: the actor's own, then :signed_in's, then :public's" do
    model = %{
      Model.__datumo_model__()
      | chapters: [
          %{
            hd(Model.__datumo_model__().chapters)
            | slices: [
                view("Everyone's shelf", :public),
                view("Account", :signed_in),
                view("My loans", :member),
                view("The desk", :librarian)
              ]
          }
        ]
    }

    assert Datumo.Menu.start(model, :member).views == ["My loans", "Account", "Everyone's shelf"]
    assert Datumo.Menu.start(model, :public).views == ["Everyone's shelf"]

    assert Datumo.Menu.start(model, nil).views ==
             ["Everyone's shelf", "Account", "My loans", "The desk"]
  end

  defp view(title, access) do
    %Datumo.Model.Slice{
      name: title,
      type: :state_view,
      access: access,
      read_model: %{module: Datumo.EntryTest.MyLoans, args: nil}
    }
  end

  test "an actor's words: the name made readable, unless said" do
    {actors, []} =
      Datumo.Model.Actor.build(
        [{:signed_in, nil, []}, {:member, [lanes: ["Member"]], []}, {:clerk, "Desk clerk", []}],
        []
      )

    assert Enum.map(actors, &{&1.name, &1.label, &1.lanes}) == [
             {:signed_in, "Signed in", []},
             {:member, "Member", ["Member"]},
             {:clerk, "Desk clerk", []}
           ]
  end

  test "what S tries: the actions of every home the actor has, together" do
    assert Datumo.Available.home_actions(Model, @both) == ["Announce"]
    assert Datumo.Available.home_actions(Model, @ana) == []
    assert Datumo.Available.home_actions(Model, nil) == ["Suggest a book"]
  end

  test "nobody: the public home, with what anyone may start" do
    assert Model.menu(nil) == %{
             actor: :public,
             label: "Visitor",
             views: [],
             actions: ["Suggest a book"],
             homes: []
           }
  end

  test "a model without actors: one home, everything the actor may call" do
    assert %{actor: nil, homes: [], views: [], actions: []} = Datumo.EntryTest.Model.menu(nil)

    assert %{actor: nil, views: ["My loans", "My loans, by id"], actions: []} =
             Datumo.EntryTest.Model.menu(%{member_id: "ana"})
  end

  test "the model as data keeps its actors" do
    model = Model.__datumo_model__()
    assert Datumo.Model.from_map(Datumo.Model.to_map(model)).actors == model.actors
  end

  test "an actor's problems" do
    slices = Datumo.Model.slices(Model.__datumo_model__())

    {[], problems} =
      Datumo.Model.Actor.build(
        [
          {:system, "System", []},
          {"member", "Member", []},
          {:member, :member, []},
          {:member, "Member", lanes: "Member"},
          {:member, "Member", home: [views: ["Borrow book", "Nope"], actions: ["My loans"]]}
        ],
        slices
      )

    assert problems == [
             "actors: :system is the app's own code, not someone: it can't be declared",
             ~s|actors: an actor is the access its slices name (an atom), not "member"|,
             "actors: :member is named with words (a string), not :member",
             "actors: :member `lanes:` is a list of the board's lane names (strings)",
             ~s(actors: :member home: "Borrow book" is a state_change, not a state_view),
             ~s(actors: :member home: "Nope" isn't a slice of the model),
             ~s(actors: :member home: "My loans" is a state_view, not a state_change)
           ]
  end

  test "the :actors rule: access and actors agree, once declared" do
    assert Datumo.Rules.Actors.check(%Datumo.Rules{model: Model}) == []
    assert Datumo.Rules.Actors.check(%Datumo.Rules{model: Datumo.EntryTest.Model}) == []

    model = %{Model.__datumo_model__() | actors: [%Datumo.Model.Actor{name: :clerk, label: "C"}]}
    Process.put(:menu_rule_model, model)

    defmodule Swapped do
      def __datumo_model__, do: Process.get(:menu_rule_model)
    end

    found = Datumo.Rules.Actors.check(%Datumo.Rules{model: Swapped})

    assert {"Borrow book", "Lending / Borrow book: `access :member` isn't a declared actor" <> _} =
             hd(found)

    assert {"clerk", "actors: :clerk is no slice's `access`"} = List.last(found)
  end

  test "the generator's edit: the block before the first chapter, an actor replaced" do
    source = """
    defmodule M do
      use Datumo.Model, name: "M"

      vocabulary do
        label :x, "X"
      end

      chapter "C" do
      end
    end
    """

    {:ok, once} = Datumo.Gen.Edit.put_actor(source, ~s(actor :member, "Member"))
    assert once =~ ~r/end\n\n  actors do\n    actor :member, "Member"\n  end\n\n  chapter/

    {:ok, twice} =
      Datumo.Gen.Edit.put_actor(once, ~s(actor :member, "Reader", lanes: ["Reader"]))

    assert twice =~ ~s(actor :member, "Reader", lanes: ["Reader"])
    refute twice =~ ~s("Member")
  end
end
