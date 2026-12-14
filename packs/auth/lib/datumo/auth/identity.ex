defmodule Datumo.Auth.Identity do
  @moduledoc """
  Who is calling, from the pack's sessions and keys: an actor
  `%{account_id:, roles:, key_id:}` (`roles` as strings; `key_id` when it
  came with an API key). Usable as the app's identity as it is
  (`identity: Datumo.Auth.Identity`), or wrapped by the app's own, which
  adds what the account has in the app:

      defmodule MyApp.Identity do
        @behaviour Datumo.Identity

        @impl true
        def identify(conn), do: conn |> Datumo.Auth.Identity.identify() |> with_exporter()

        @impl true
        def allowed?(actor, access), do: Datumo.Auth.Identity.allowed?(actor, access)
        …
      end

  `allowed?/2` answers `:signed_in` (any account), and any role the
  account has (`:admin`). A key acts as its account, with its roles.
  """
  @behaviour Datumo.Identity

  @doc "`:signed_in` for any account; a role for an account that has it."
  @impl true
  def allowed?(%{account_id: id}, :signed_in) when is_binary(id), do: true

  def allowed?(%{account_id: id, roles: roles}, role) when is_binary(id) and is_list(roles),
    do: to_string(role) in roles

  def allowed?(_actor, _access), do: false

  @doc """
  What the events keep of who caused them, and what a pack's hooks get
  (`may_register?/2`): the account, its roles, the key.
  """
  @impl true
  def audit(%{account_id: id} = actor) do
    %{"account_id" => id, "roles" => Map.get(actor, :roles, [])}
    |> then(&if(actor[:key_id], do: Map.put(&1, "key_id", actor.key_id), else: &1))
  end

  def audit(_actor), do: %{}

  @doc """
  The actor of a web request: an API key in `Authorization: Bearer …`, or
  the session `Datumo.Auth.Plug` found in the cookie; `nil` for no one.
  """
  @impl true
  def identify(conn) do
    case Plug.Conn.get_req_header(conn, "authorization") do
      ["Bearer " <> token | _] -> from_key(String.trim(token))
      _ -> conn.assigns[:datumo_auth]
    end
  end

  @doc """
  The actor of a session token, or `nil` when it isn't valid now (or there
  is no token: `from_session(session["auth_token"])` in a LiveView's
  `on_mount`).
  """
  def from_session(token, model \\ model())
  def from_session(token, _model) when not is_binary(token) or token == "", do: nil

  def from_session(token, model) do
    case model.read("datumo.auth/Session", %{token: token}, :system) do
      %{valid: true} = session -> session_actor(model, session)
      _ -> nil
    end
  end

  @doc """
  The actor of a valid session (what "Session" reads), or `nil` when its
  account can't act any more: erased, not active, or its sessions revoked
  since this one opened ("Revoke sessions", a password changed or reset).
  """
  def session_actor(model \\ model(), %{account_id: id, opened_at: opened_at}) do
    account = account(model, id)

    if usable?(account) and
         (account[:revoked_before] == nil or
            not Datumo.Auth.AccountEvents.before?(opened_at, account.revoked_before)),
       do: %{account_id: id, roles: account.roles, key_id: nil}
  end

  @doc """
  The actor of an API key's token, or `nil` when no valid key has it, or
  its account can't act any more (erased, not active).
  """
  def from_key(token, model \\ model()) do
    with %{valid: true} = key <- model.read("datumo.auth/Key caller", %{token: token}, :system),
         account <- account(model, key.account_id),
         true <- usable?(account) do
      %{account_id: key.account_id, roles: account.roles, key_id: key.key_id}
    else
      _ -> nil
    end
  end

  defp account(model, id), do: model.read("datumo.auth/Account", %{account_id: id}, :system)

  # An account that exists, is active (or from before version 2) and still
  # has its email: an erased one reads it as forgotten.
  defp usable?(%{email: email} = account) when is_binary(email) and email != "",
    do: Map.get(account, :status) in [nil, "active"]

  defp usable?(_account), do: false

  @doc "The actor of an account (its roles read now)."
  def actor(model \\ model(), account_id, key_id) do
    roles =
      case model.read("datumo.auth/Account", %{account_id: account_id}, :system) do
        %{roles: roles} -> roles
        _ -> []
      end

    %{account_id: account_id, roles: roles, key_id: key_id}
  end

  defp model, do: Datumo.Pack.app_model(Datumo.Auth)
end
