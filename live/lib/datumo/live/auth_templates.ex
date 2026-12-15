defmodule Datumo.Live.AuthTemplates do
  @moduledoc false
  # What `mix datumo.live.install --auth` writes into the app: signing in and
  # out with datumo_auth, and, in development, its accounts a click away.
  # Every file is the app's once written.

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

  @doc "Signing in: the page."
  def session_html(web) do
    ~s'''
    defmodule #{web}.SessionHTML do
      @moduledoc "The sign-in page. Yours."
      use #{web}, :html

      alias #{web}.UI

      def new(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Sign in" />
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
          </UI.card>
        </main>
        """
      end
    end
    '''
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
  def account_bar(web, app) do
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
          if dev?,
            do: Map.keys(#{web}.DevSessionController.accounts()) ++ ["nobody"],
            else: []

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
            <.link :if={@actor} href="/sign-out" method="delete" class="underline hover:text-ink">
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
  def router_block(web, app) do
    """

      # Signing in and out (datumo_auth): #{web}.SessionController.
      scope "/", #{web} do
        pipe_through :browser

        get "/sign-in", SessionController, :new
        post "/sign-in", SessionController, :create
        delete "/sign-out", SessionController, :delete
      end

      # In development, sign in as an account of config/dev.exs: /dev/as/<name>.
      if Application.compile_env(:#{app}, :dev_routes) do
        scope "/dev", #{web} do
          pipe_through :browser

          get "/as/:who", DevSessionController, :as
        end
      end\
    """
  end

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
