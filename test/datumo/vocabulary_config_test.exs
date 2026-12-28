defmodule Datumo.VocabularyConfigTest do
  # Application env is global: not async.
  use ExUnit.Case, async: false

  alias Datumo.Vocabulary

  @model %Datumo.Model{}

  setup do
    before = Application.get_env(:datumo, :words)

    on_exit(fn ->
      if before,
        do: Application.put_env(:datumo, :words, before),
        else: Application.delete_env(:datumo, :words)
    end)
  end

  test "the app's words for the entry point's errors come before Datumo's, and only for those" do
    Application.put_env(:datumo, :words,
      forbidden: "No tienes permiso para esto.",
      retired_slice: "Esa acción ya no está disponible.",
      book_lost: "Not read from here."
    )

    assert Vocabulary.message(@model, nil, :forbidden) ==
             "No tienes permiso para esto."

    assert Vocabulary.message(@model, nil, :retired_slice) ==
             "Esa acción ya no está disponible."

    assert Vocabulary.message(@model, nil, :store_unavailable) ==
             Vocabulary.defaults()[:store_unavailable]

    assert Vocabulary.message(@model, nil, :book_lost) == "Book lost"
    refute Vocabulary.message?(@model, nil, :forbidden)
  end

  test "without config, Datumo's own" do
    Application.delete_env(:datumo, :words)

    assert Vocabulary.message(@model, nil, :forbidden) ==
             "You aren't allowed to do this."
  end
end
