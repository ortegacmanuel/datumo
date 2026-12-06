defmodule Datumo.Identity do
  @moduledoc """
  Who is calling, as the app knows it. Datumo doesn't authenticate and knows
  nothing of accounts: the app does, and hands Datumo an **actor** (any term:
  a user struct, a map of claims) with every call to its model's entry point.
  This behaviour is how Datumo asks the app about that actor.

      defmodule Library.Identity do
        @behaviour Datumo.Identity

        @impl true
        def allowed?(%{member_id: id}, :member) when is_binary(id), do: true
        def allowed?(%{librarian?: true}, :librarian), do: true
        def allowed?(_actor, _access), do: false

        @impl true
        def audit(%{member_id: id}), do: %{"member_id" => id}
      end

      defmodule Library.Model do
        use Datumo.Model,
          name: "Lending library",
          store: {Library.Application, :fact_db, []},
          identity: Library.Identity
        …
      end

  ## Where each check lives

    * **Authentication** — the app's (a session, a token). Datumo is given
      the actor it found.
    * **Access to a slice** — declared in the model (`access :member`), the
      board's actor lane being its source, and answered here by
      `allowed?/2`. `:public` slices skip it. A slice without `access` can't be
      called through the entry point at all.
    * **Ownership** ("is this loan this member's?") — the decider's, against
      the events, with its scenarios. The actor reaches it as command fields
      the server fills: the command's `generated(actor)` (see
      `Datumo.Command`), never the request.
    * **Which rows a view shows** — the read model's `scope(actor)`: the
      arguments it returns override the caller's.
    * **Whether a view of one record shows at all** — the read model's
      `visible?(view, actor)`: when false, the record reads as missing.

  The actor `:system` is Datumo's own: automations act as it, and it passes
  every access check. Only code inside the app can name it; a transport never
  builds it from a request.
  """

  @typedoc "Whatever the app uses to say who is calling."
  @type actor :: term()

  @doc "Whether `actor` may call a slice declared with `access`."
  @callback allowed?(actor(), access :: atom()) :: boolean()

  @doc """
  What the stored events say about who caused them: a JSON-able map, kept in
  each event's metadata under `"actor"`. Optional; without it, nothing about
  the actor is kept.
  """
  @callback audit(actor()) :: map()

  @doc """
  Who a web request is (`Datumo.Web`): the actor, or `nil` when the request
  says no one (only `:public` slices answer it). Check the session, the
  token, the signature here: Datumo doesn't. Never return `:system`.
  Optional; without it, every request is anonymous.
  """
  @callback identify(conn :: term()) :: actor() | nil

  @optional_callbacks audit: 1, identify: 1
end
