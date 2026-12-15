defmodule Datumo.Live.AuthTemplates do
  @moduledoc false
  # Who is calling, as `mix datumo.live.install` writes it into the app.
  # Without --auth: in development, fake accounts a click away
  # (`Datumo.Live.Dev`), nobody elsewhere. With --auth: signing in and out
  # with datumo_auth, and in development its real accounts a click away. Both
  # give the same actor, `%{account_id:, roles:}`. Every file is the app's
  # once written; --auth replaces the fake ones only while they're as written.

  @doc "Who is calling, before sign-in: in development, the account chosen."
  def fake_actor(web, app) do
    ~s'''
    defmodule #{web}.Actor do
      @moduledoc """
      Who is calling, for every page (`on_mount`): `socket.assigns.actor`, an
      account `%{account_id:, roles:}`, or nil for nobody, who reaches only
      the `:public` slices. Written by `mix datumo.live.install`; yours.

      There's no sign-in yet: in development the bar at the top acts as a
      fake account (`/dev/as/<name>`, #{web}.DevSessionController), and
      elsewhere nobody is anyone. The accounts have the shape datumo_auth's
      have, so `mix datumo.live.install --auth` swaps this module for one
      that reads the session's real account, and nothing else changes.
      """
      import Phoenix.Component, only: [assign: 3]

      def on_mount(:default, _params, session, socket) do
        {:cont,
         socket
         |> assign(:actor, actor(session))
         |> assign(:dev_as, session["dev_as"])}
      end

      @doc "The actor of a browser session, or nil."
      def actor(session) do
        if Application.get_env(:#{app}, :dev_routes, false),
          do: #{web}.DevSessionController.actors()[session["dev_as"]]
      end
    end
    '''
  end

  @doc "In development, before sign-in: act as one of the fake accounts."
  def fake_dev_session_controller(web, app, model) do
    ~s'''
    defmodule #{web}.DevSessionController do
      @moduledoc """
      In development only (`:dev_routes`): `/dev/as/<name>` acts as one of the
      fake accounts (`Datumo.Live.Dev`: one per access the model names, or
      `config :#{app}, #{web}.DevSessionController, actors: …`);
      `/dev/as/nobody` as nobody.
      """
      use #{web}, :controller

      def as(conn, %{"who" => "nobody"}),
        do: conn |> delete_session("dev_as") |> redirect(to: ~p"/")

      def as(conn, %{"who" => who}) do
        if Map.has_key?(actors(), who),
          do: conn |> put_session("dev_as", who) |> redirect(to: ~p"/"),
          else: conn |> put_flash(:error, "No development account \#{who}.") |> redirect(to: ~p"/")
      end

      @doc "The fake accounts, by name."
      def actors do
        configured = Application.get_env(:#{app}, __MODULE__, [])[:actors]
        Datumo.Live.Dev.actors(#{inspect(model)}, configured)
      end

      @doc "The names the bar offers."
      def names, do: Datumo.Live.Dev.names(actors())
    end
    '''
  end

  @doc "The bar at the top, before sign-in: development only."
  def fake_account_bar(web, app) do
    ~s'''
    defmodule #{web}.AccountBar do
      @moduledoc """
      The bar at the top of every page (the root layout). In development
      (`:dev_routes`): who you're acting as, and the other fake accounts a
      click away. Elsewhere nothing, until people sign in (`mix
      datumo.live.install --auth`). Yours.
      """
      use Phoenix.Component

      attr :actor, :any, default: nil
      attr :dev_as, :string, default: nil

      def bar(assigns) do
        assigns =
          assign(assigns,
            names:
              if(Application.get_env(:#{app}, :dev_routes, false),
                do: #{web}.DevSessionController.names(),
                else: []
              )
          )

        ~H"""
        <div
          :if={@names != []}
          class="flex flex-wrap items-center gap-3 border-b border-line bg-warn-soft px-4 py-1.5 text-xs text-ink-soft"
        >
          <span>Development · <strong class="text-ink">{(@actor && @dev_as) || "nobody"}</strong></span>
          <a
            :for={name <- @names}
            :if={name != ((@actor && @dev_as) || "nobody")}
            href={"/dev/as/" <> name}
            class="underline hover:text-ink"
          >
            {name}
          </a>
        </div>
        """
      end
    end
    '''
  end

  @doc "Who is calling: the session's account (datumo_auth)."
  def actor(web, key) do
    ~s'''
    defmodule #{web}.Actor do
      @moduledoc """
      Who is calling, for every page (`on_mount`): `socket.assigns.actor`, the
      account signed in on this browser (datumo_auth's session actor,
      `%{account_id:, roles:}`), or nil for nobody, who reaches only the
      `:public` slices. Written by `mix datumo.live.install --auth`; yours.

      `dev_as` is the development account the bar at the top signed in as
      (#{web}.DevSessionController), nil otherwise.
      """
      import Phoenix.Component, only: [assign: 3]

      def on_mount(:default, _params, session, socket) do
        {:cont,
         socket
         |> assign(:actor, actor(session))
         |> assign(:dev_as, session["dev_as"])}
      end

      @doc "The actor of a browser session, or nil."
      def actor(session), do: Datumo.Auth.Identity.from_session(session[#{inspect(key)}])
    end
    '''
  end

  @doc "Signing in and out: the controller."
  def session_controller(web) do
    ~s'''
    defmodule #{web}.SessionController do
      @moduledoc """
      Signing in and out (datumo_auth's `Datumo.Auth.Plug`). Yours: where a
      person goes after, and the words.
      """
      use #{web}, :controller

      def new(conn, _params), do: render(conn, :new, form: form(""), error: nil)

      def create(conn, %{"session" => %{"email" => email, "password" => password}}) do
        case Datumo.Auth.Plug.sign_in(conn, email, password) do
          {:ok, conn} ->
            conn |> delete_session("dev_as") |> redirect(to: ~p"/")

          {:error, {:throttled, seconds}} ->
            conn
            |> put_status(429)
            |> render(:new, form: form(email), error: "Too many tries: wait \#{seconds} seconds.")

          {:error, _} ->
            conn
            |> put_status(401)
            |> render(:new,
              form: form(email),
              error: "That email and password don't match an account."
            )
        end
      end

      defp form(email), do: Phoenix.Component.to_form(%{"email" => email}, as: :session)

      def delete(conn, _params) do
        conn
        |> Datumo.Auth.Plug.sign_out()
        |> delete_session("dev_as")
        |> redirect(to: ~p"/")
      end
    end
    '''
  end

  @doc """
  Signing in: the page. `links`: `:sign_up` (a link to create an account),
  `:reset` (to the forgotten-password page).
  """
  def session_html(web, links \\ []) do
    ~s'''
    defmodule #{web}.SessionHTML do
      @moduledoc "The sign-in page. Yours."
      use #{web}, :html

      alias #{web}.UI

      def new(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Sign in" />
          <UI.flash_group flash={@flash} />
          <UI.notice :if={@error} tone={:alert} id="sign-in-error">{@error}</UI.notice>
          <UI.card>
            <.form for={@form} action={~p"/sign-in"} id="sign-in">
              <UI.field field={@form[:email]} label="Email" input="email" required autocomplete="username" />
              <UI.field
                field={@form[:password]}
                label="Password"
                input="password"
                required
                autocomplete="current-password"
              />
              <UI.button type="submit">Sign in</UI.button>
            </.form>
          </UI.card>#{session_links(links)}
        </main>
        """
      end
    end
    '''
  end

  defp session_links([]), do: ""

  defp session_links(links) do
    items =
      for link <- [:reset, :sign_up], link in links do
        case link do
          :reset ->
            ~s|<.link href={~p"/forgot-password"} class="underline">Forgot your password?</.link>|

          :sign_up ->
            ~s|<.link href={~p"/sign-up"} class="underline">Create an account</.link>|
        end
      end

    ~s|\n      <p class="mt-4 flex gap-4 text-sm text-ink-soft">\n        | <>
      Enum.join(items, "\n        ") <> "\n      </p>"
  end

  @doc "In development: sign in as one of the dev accounts."
  def dev_session_controller(web, app, model) do
    ~s'''
    defmodule #{web}.DevSessionController do
      @moduledoc """
      In development only (`:dev_routes`): `/dev/as/<name>` signs in as one of
      the accounts in `config :#{app}, #{web}.DevSessionController, accounts:`
      (`config/dev.exs`), real accounts of the app's model, registered and
      given their roles the first time; `/dev/as/nobody` signs out.
      """
      use #{web}, :controller

      @model #{inspect(model)}

      def as(conn, %{"who" => "nobody"}) do
        conn |> Datumo.Auth.Plug.sign_out() |> delete_session("dev_as") |> redirect(to: ~p"/")
      end

      def as(conn, %{"who" => who}) do
        case accounts()[who] do
          nil ->
            conn |> put_flash(:error, "No development account \#{who}.") |> redirect(to: ~p"/")

          account ->
            ensure(account)

            case Datumo.Auth.Plug.sign_in(conn, account[:email], account[:password]) do
              {:ok, conn} ->
                conn |> put_session("dev_as", who) |> redirect(to: ~p"/")

              {:error, reason} ->
                conn
                |> put_flash(:error, "\#{who} can't sign in: \#{inspect(reason)}")
                |> redirect(to: ~p"/")
            end
        end
      end

      @doc "The development accounts, by name."
      def accounts, do: Application.get_env(:#{app}, __MODULE__, [])[:accounts] || %{}

      @doc "The names the bar offers."
      def names, do: Enum.sort(Map.keys(accounts())) ++ ["nobody"]

      # Registered the first time (refused after: it exists), and its roles
      # granted each time, so a role added in the config is there next time.
      defp ensure(account) do
        @model.execute(
          "datumo.auth/Register account",
          %{email: account[:email], password: account[:password]},
          :system
        )

        for role <- account[:roles] || [] do
          @model.execute(
            "datumo.auth/Grant role",
            %{email: account[:email], role: to_string(role)},
            :system
          )
        end
      end
    end
    '''
  end

  @doc "The bar at the top: signed in or not; in development, the accounts."
  def account_bar(web, app, opts \\ []) do
    ~s'''
    defmodule #{web}.AccountBar do
      @moduledoc """
      The bar at the top of every page (the root layout): sign in, or sign
      out; in development (`:dev_routes`), who you are and the other
      development accounts a click away. Yours.
      """
      use Phoenix.Component

      attr :actor, :any, default: nil
      attr :dev_as, :string, default: nil

      def bar(assigns) do
        dev? = Application.get_env(:#{app}, :dev_routes, false)

        names =
          if dev?, do: #{web}.DevSessionController.names(), else: []

        assigns = assign(assigns, dev?: dev?, names: names)

        ~H"""
        <div class={[
          "flex flex-wrap items-center gap-3 border-b border-line px-4 py-1.5 text-xs text-ink-soft",
          @dev? && "bg-warn-soft"
        ]}>
          <span :if={@dev?}>
            Development · <strong class="text-ink">{@dev_as || (@actor && "signed in") || "nobody"}</strong>
          </span>
          <a
            :for={name <- @names}
            :if={name != (@dev_as || (!@actor && "nobody"))}
            href={"/dev/as/" <> name}
            class="underline hover:text-ink"
          >
            {name}
          </a>
          <span class="ml-auto">
            #{if opts[:account], do: ~s|<.link :if={@actor} href="/account" class="mr-3 underline hover:text-ink">Account</.link>\n            |, else: ""}<.link :if={@actor} href="/sign-out" method="delete" class="underline hover:text-ink">
              Sign out
            </.link>
            <.link :if={!@actor} href="/sign-in" class="underline hover:text-ink">Sign in</.link>
          </span>
        </div>
        """
      end
    end
    '''
  end

  @doc "The routes, inside the router."
  def router_block(web, _app) do
    """

      # Signing in and out (datumo_auth): #{web}.SessionController.
      scope "/", #{web} do
        pipe_through :browser

        get "/sign-in", SessionController, :new
        post "/sign-in", SessionController, :create
        delete "/sign-out", SessionController, :delete
      end
    \
    """
  end

  @doc "The development route: act as someone, /dev/as/<name>."
  def dev_router_block(web, app) do
    """

      # In development, act as someone: /dev/as/<name> (#{web}.DevSessionController).
      if Application.compile_env(:#{app}, :dev_routes) do
        scope "/dev", #{web} do
          pipe_through :browser

          get "/as/:who", DevSessionController, :as
        end
      end\
    """
  end

  @doc "The marker of the development route."
  def dev_router_marker, do: ~s(get "/as/:who", DevSessionController, :as)

  @doc "The marker of the routes above."
  def router_marker, do: "# Signing in and out (datumo_auth)"

  @doc "The plug, in the `:browser` pipeline."
  def plug_line, do: "    plug Datumo.Auth.Plug"

  @doc "The dev accounts, appended to config/dev.exs."
  def dev_config(web, app, accounts) do
    entries =
      Enum.map_join(accounts, ",\n", fn {name, roles} ->
        password = :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)

        ~s(    "#{name}" => [email: "#{name}@example.test", password: "#{password}", roles: #{inspect(roles)}])
      end)

    """

    # Development accounts (mix datumo.live.install --auth): sign in as one at
    # /dev/as/<name>, or from the bar at the top. Real accounts of the model,
    # registered the first time; their passwords are for this machine only.
    config :#{app}, #{web}.DevSessionController,
      accounts: %{
    #{entries}
      }
    """
  end
end
