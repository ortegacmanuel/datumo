defmodule Datumo.Live.Dev do
  @moduledoc """
  Development, before people sign in: who a page may act as.

  An actor is an account, `%{account_id:, roles:}` with its roles as
  strings, the same shape `datumo_auth`'s sessions give, so nothing that
  reads the actor (a command's `generated/1`, a view's `scope/1`, the
  identity's `allowed?/2`) changes when real sign-in comes.

  Without configuration, there's one per access the model's slices name and
  per actor it declares (`student` → `%{account_id: "student", roles:
  ["student"]}`; `:signed_in` → an account with no role), so a new slice's
  access is a click away. The app can list its own instead (someone with two
  roles, say), in `config/dev.exs`:

      config :my_app, MyAppWeb.DevSessionController,
        actors: %{
          "ana" => %{account_id: "ana", roles: ["student"]},
          "dee" => %{account_id: "dee", roles: ["student", "admin"]}
        }
  """

  @doc "The development actors, by name: `configured`, or the model's."
  def actors(model, configured \\ nil)

  def actors(_model, configured) when is_map(configured) and map_size(configured) > 0,
    do: configured

  def actors(model, _configured) do
    data = model.__datumo_model__()

    names =
      Enum.map(data.actors, & &1.name) ++
        for {_chapter, slice} <- Datumo.Model.slices(data), do: slice.access

    for name <- Enum.uniq(names),
        is_atom(name) and name not in [nil, :public, :system],
        into: %{} do
      roles = if name == :signed_in, do: [], else: [to_string(name)]
      {to_string(name), %{account_id: to_string(name), roles: roles}}
    end
  end

  @doc "The names to choose from: the actors', then `nobody`."
  def names(actors), do: Enum.sort(Map.keys(actors)) ++ ["nobody"]
end
