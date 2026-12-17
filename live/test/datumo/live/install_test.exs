defmodule Datumo.Live.InstallTest do
  use ExUnit.Case, async: true

  alias Datumo.Live.{App, Templates}

  @tag :tmp_dir
  test "a module the app already defines elsewhere isn't written again", %{tmp_dir: dir} do
    path = Path.join(dir, "ui.ex")

    assert ExUnit.CaptureIO.capture_io(fn ->
             send(self(), App.write_new(path, "defmodule Datumo.Live.App do\nend\n"))
           end) =~ "already defines its module"

    assert_received :kept
    refute File.exists?(path)
  end

  test "the tokens leave out what the app's theme defines" do
    defined = MapSet.new(["--font-sans", "--color-ink"])
    tokens = Templates.tokens(defined)

    refute tokens =~ "--font-sans"
    refute tokens =~ "--color-ink:"
    assert tokens =~ "--font-display"
    assert tokens =~ "--color-ink-soft"
    assert Templates.tokens() =~ "--font-sans"
  end
end
