if Code.ensure_loaded?(Plug) do
  defmodule Datumo.Health do
    @moduledoc """
    `/up`: whether the app can serve, for the deploy's health check and an
    uptime monitor. `200 ok` only when:

      * the FACT store is open (`Fact.ready?/1`);
      * the runtime (`Datumo.App`) is up, with every processor started;
      * when the model declares personal fields, the personal layer is up,
        which it is only after applying the ledger again.

    Otherwise `503` with one word for the first thing missing (`store`,
    `runtime`, `personal`). Nothing else in the body: it's public.

    In a Phoenix app, in the endpoint, before the router (no session, no
    CSRF, no logging of every probe):

        plug Datumo.Health, model: Shop.Model

    It answers `GET /up` (or `path:`) and passes every other request on.
    Options: `model:` (required), `database:` (the store's name, default
    `"fact_db"`), `path:` (default `"/up"`).

    `status/1` gives the same checks as a map, for the console.
    """
    @behaviour Plug

    import Plug.Conn

    @impl true
    def init(opts) do
      %{
        model: Keyword.fetch!(opts, :model),
        database: Keyword.get(opts, :database, "fact_db"),
        path: opts |> Keyword.get(:path, "/up") |> String.split("/", trim: true)
      }
    end

    @impl true
    def call(%Plug.Conn{method: method, path_info: path} = conn, %{path: path} = opts)
        when method in ["GET", "HEAD"] do
      {status, body} =
        case failing(status(Map.to_list(Map.take(opts, [:model, :database])))) do
          nil -> {200, "ok"}
          what -> {503, Atom.to_string(what)}
        end

      conn
      |> put_resp_content_type("text/plain")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(status, body)
      |> halt()
    end

    def call(conn, _opts), do: conn

    @doc """
    Each check, `true` when it passes: `%{store:, runtime:, personal:}`
    (`personal` is `true` when the model declares no personal fields). With
    an erasure ledger mirror (`Datumo.Ledger.Mirror`), also
    `ledger_mirror:`, its `status/1`, which `/up` doesn't check. With
    capabilities in use (`Datumo.Capability`), `capabilities:` (each one's
    status, shown) and `capabilities_live:` (`false` when one whose
    `live?/1` gates `/up` isn't live).
    """
    def status(opts) do
      model = Keyword.fetch!(opts, :model)
      database = Keyword.get(opts, :database, "fact_db")

      %{
        store: Fact.ready?(database) == true,
        runtime: runtime_up?(model),
        personal: personal_up?(model)
      }
      |> Map.merge(mirror(model))
      |> Map.merge(capabilities(model))
    end

    # The capabilities the app uses: each one's status (shown), and the
    # names of those whose `live?/1` fails (they gate `/up`).
    defp capabilities(model) do
      case Datumo.Capability.status(model) do
        empty when empty == %{} ->
          %{}

        status ->
          %{capabilities: status, capabilities_live: Datumo.Capability.not_live(model) == []}
      end
    rescue
      ArgumentError -> %{}
    end

    # The erasure ledger's mirror, when there is one: how far behind it is.
    # Shown, not checked: `/up` stays green while the remote is down.
    defp mirror(model) do
      case :persistent_term.get({Datumo.Store.Personal, model}, nil) do
        %{ledger: {Datumo.Ledger.Mirror, pid}} ->
          %{ledger_mirror: Datumo.Ledger.Mirror.status(pid)}

        _ ->
          %{}
      end
    end

    defp failing(status) do
      Enum.find([:store, :runtime, :personal], &(not status[&1])) ||
        if(status[:capabilities_live] == false, do: :capabilities)
    end

    defp runtime_up?(model) do
      case Datumo.App.whereis(model) do
        nil ->
          false

        pid ->
          pid
          |> Supervisor.which_children()
          |> Enum.all?(fn {_, child, _, _} -> is_pid(child) end)
      end
    catch
      :exit, _ -> false
    end

    defp personal_up?(model) do
      Datumo.Model.personal(model.__datumo_model__()) == %{} or
        :persistent_term.get({Datumo.Store.Personal, model}, nil) != nil
    end
  end
end
