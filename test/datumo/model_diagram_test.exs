defmodule Datumo.Model.DiagramTest do
  use ExUnit.Case, async: true

  alias Datumo.Model.Diagram

  @jobs Datumo.Jobs.Model.__datumo_model__()
  @entry Datumo.EntryTest.Model.__datumo_model__()

  describe "html/2" do
    test "is one self-contained page: an index and a page per chapter" do
      html = Diagram.html(@jobs)

      assert html =~ "<!DOCTYPE html>"
      assert html =~ ~s(<section class="page" id="index">)
      assert html =~ ~s(<a href="#c1">Jobs</a>)
      assert html =~ ~s(<section class="page" id="c1">)
      refute html =~ "<script"
      refute html =~ ~r/(src|href)="https?:/
    end

    test "draws each slice's elements in its lane, with the arrows between them" do
      html = Diagram.html(@jobs)

      assert html =~ ~s(<g class="box command"><title>RequestJob</title>)
      assert html =~ ~s(<g class="box event"><title>JobRequested</title>)
      assert html =~ ~s(<g class="box view"><title>Jobs to do</title>)
      assert html =~ ~s(<g class="box processor"><title>Worker</title>)
      # a step nobody sees has nothing up top (since 0.7.105, as in the IDE)
      refute html =~ ~s(<g class="box access">)
      # Event Modeling's lanes: the processors in the system's, the app's events
      assert html =~ ">System (Automation)</text>"
      assert html =~ ">Jobs</text>"

      # command → event (3), event → view (2), processor → command (2);
      # view → processor, dashed, one per automation (2)
      assert count(html, ~s(class="edge")) == 7
      assert count(html, ~s(class="edge todo")) == 2
    end

    test "each slice's card has its scenarios and where its events come from" do
      html = Diagram.html(@entry)

      assert html =~ ~s(<span class="kind">state change</span> Borrow book)
      assert html =~ "<dt>access</dt><dd>member</dd>"
      assert html =~ "internal (no access)"
      assert html =~ ~s(<table class="scenarios">)
      assert html =~ "(produced elsewhere)"
    end

    test "escapes names" do
      model = %{@jobs | name: "Jobs <&> \"more\""}
      assert Diagram.html(model) =~ "<title>Jobs &lt;&amp;&gt; &quot;more&quot;</title>"
    end

    test "chapter: draws one chapter, by name or position" do
      assert Diagram.html(@jobs, chapter: 1) == Diagram.html(@jobs, chapter: "Jobs")

      assert_raise ArgumentError, ~r/no chapter "Nope"/, fn ->
        Diagram.html(@jobs, chapter: "Nope")
      end
    end
  end

  describe "mermaid/2" do
    test "is a flowchart with a subgraph per chapter and slice" do
      mermaid = Diagram.mermaid(@jobs)

      assert mermaid =~ ~r/\Aflowchart LR\n/
      assert mermaid =~ ~s(subgraph c1["Jobs"])
      assert mermaid =~ ~s(subgraph s1["Request job"])
      assert mermaid =~ ~s(k1["RequestJob"]:::command)
      assert mermaid =~ "k1 --> e1"
      assert mermaid =~ "p3 --> k3"
      assert mermaid =~ "v1 -.-> p3"
      assert mermaid =~ "classDef event"
      # JobDone, produced by two slices, is one node
      assert length(String.split(mermaid, ~s(e2["JobDone"]))) == 2
    end

    test "an event read but produced outside the drawing is marked" do
      mermaid = Diagram.mermaid(@entry)
      assert mermaid =~ ~r/\["BookAdded<br\/><small>produced elsewhere<\/small>"\]:::outside/
    end
  end

  defp count(text, part), do: length(String.split(text, part)) - 1

  test "a retired slice (a tombstone) is drawn with its events only" do
    html = Datumo.Model.Diagram.html(Datumo.LifecycleTest.Model.__datumo_model__())
    assert html =~ "<svg"
  end
end
