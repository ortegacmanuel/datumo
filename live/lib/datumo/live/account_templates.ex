defmodule Datumo.Live.AccountTemplates do
  @moduledoc """
  The account pages `mix datumo.live.install --auth` writes beside sign-in,
  as the app's own files: signing up (when the model lets anyone register),
  and, with datumo_auth's model version 2, accepting an invitation,
  resetting a forgotten password, changing it and signing out everywhere.

  A mail's link (`link/2` of the pack's hooks) leads to a page that only
  shows (GET); its button does the work (POST), so a mail scanner opening
  the link doesn't use it up.
  """

  @doc "Which pages: `sign_up?` (Register account is `:public`), `version` (the pack line's)."
  def pages(%{sign_up?: sign_up?, version: version}),
    do: %{sign_up?: sign_up?, v2?: version >= 2}

  @doc "The slices the account pages serve."
  def slices(pages) do
    (if(pages.sign_up?, do: ["Register account"], else: []) ++
       if(pages.v2?,
         do: [
           "Accept invitation",
           "Request password reset",
           "Reset password",
           "Change password",
           "Revoke sessions"
         ],
         else: []
       ))
    |> Enum.map(&("datumo.auth/" <> &1))
  end

  @doc "The account controller."
  def controller(web, model, pages) do
    ~s'''
    defmodule #{web}.AccountController do
      @moduledoc """
      A person's account, beside signing in (`#{web}.SessionController`):
      #{Enum.join(summary(pages), "; ")}.
      Through datumo_auth's slices; yours: where a person goes after, and
      the words.
      """
      use #{web}, :controller

      alias Datumo.Auth.Plug, as: Auth

      @model #{inspect(model)}

      @doc false
      # The slices these pages serve (`mix datumo.live.check` counts them).
      def __datumo_live_slices__,
        do: %{model: @model, slices: #{inspect(slices(pages))}}
    #{if pages.sign_up?, do: sign_up_actions(), else: ""}#{if pages.v2?, do: v2_actions(web), else: ""}
      # A refusal or a form's errors, in the model's words.
      defp say(title, %Ecto.Changeset{} = changeset) do
        @model
        |> Datumo.Live.errors("datumo.auth/" <> title, changeset)
        |> Map.values()
        |> List.flatten()
        |> Enum.join(" ")
      end

      defp say(title, reason), do: Datumo.Live.message(@model, "datumo.auth/" <> title, reason)

      defp form(params, as), do: Phoenix.Component.to_form(params, as: as)
    end
    '''
  end

  defp summary(pages) do
    if(pages.sign_up?, do: ["signing up"], else: []) ++
      if pages.v2?,
        do: [
          "accepting an invitation",
          "resetting a forgotten password",
          "changing it",
          "signing out everywhere"
        ],
        else: []
  end

  defp sign_up_actions do
    ~S'''

      ## Signing up: anyone registers an account, then is signed in.

      def sign_up(conn, _params),
        do: render(conn, :sign_up, form: form(%{"email" => ""}, :account), error: nil)

      def register(conn, %{"account" => %{"email" => email, "password" => password}}) do
        with {:ok, _} <-
               @model.execute(
                 "datumo.auth/Register account",
                 %{email: email, password: password},
                 conn.assigns[:datumo_auth]
               ),
             {:ok, conn} <- Auth.sign_in(conn, email, password) do
          conn |> delete_session("dev_as") |> redirect(to: ~p"/")
        else
          {:error, reason} ->
            conn
            |> put_status(422)
            |> render(:sign_up,
              form: form(%{"email" => email}, :account),
              error: say("Register account", reason)
            )
        end
      end
    '''
  end

  defp v2_actions(web) do
    ~s'''

      ## An invitation's link: the invited person sets a password.

      def invitation(conn, %{"token" => token}),
        do: render(conn, :invitation, token: token, form: form(%{}, :account), error: nil)

      def accept(conn, %{"token" => token, "account" => %{"password" => password}}) do
        case @model.execute("datumo.auth/Accept invitation", %{token: token, password: password}, :system) do
          {:ok, _} ->
            conn
            |> put_flash(:info, "Your account is ready: sign in.")
            |> redirect(to: ~p"/sign-in")

          {:error, reason} ->
            conn
            |> put_status(422)
            |> render(:invitation,
              token: token,
              form: form(%{}, :account),
              error: say("Accept invitation", reason)
            )
        end
      end

      ## A forgotten password: a link by mail, then a new password.

      def forgot(conn, _params),
        do: render(conn, :forgot, form: form(%{"email" => ""}, :account), sent: false)

      # The same answer whether or not the email has an account.
      def request_reset(conn, %{"account" => %{"email" => email}}) do
        @model.execute("datumo.auth/Request password reset", %{email: email}, :system)
        render(conn, :forgot, form: form(%{"email" => email}, :account), sent: true)
      end

      def reset(conn, %{"token" => token}),
        do: render(conn, :reset, token: token, form: form(%{}, :account), error: nil)

      def reset_password(conn, %{"token" => token, "account" => %{"password" => password}}) do
        case @model.execute("datumo.auth/Reset password", %{token: token, password: password}, :system) do
          {:ok, _} ->
            conn
            |> put_flash(:info, "Your new password is set: sign in.")
            |> redirect(to: ~p"/sign-in")

          {:error, reason} ->
            conn
            |> put_status(422)
            |> render(:reset, token: token, form: form(%{}, :account), error: say("Reset password", reason))
        end
      end

      ## The signed-in person's account: a new password, signing out everywhere.

      def account(conn, _params) do
        if conn.assigns[:datumo_auth],
          do: render(conn, :account, form: form(%{}, :account), error: nil),
          else: redirect(conn, to: ~p"/sign-in")
      end

      def change_password(conn, %{"account" => params}) do
        case Auth.change_password(conn, params["current_password"], params["password"]) do
          {:ok, conn} ->
            conn |> put_flash(:info, "Your password is changed.") |> redirect(to: ~p"/account")

          {:error, reason} ->
            conn
            |> put_status(422)
            |> render(:account, form: form(%{}, :account), error: say("Change password", reason))
        end
      end

      def sign_out_everywhere(conn, _params) do
        case Auth.sign_out_everywhere(conn) do
          {:ok, conn} ->
            conn
            |> put_flash(:info, "Every other device is signed out.")
            |> redirect(to: ~p"/account")

          {:error, _} ->
            redirect(conn, to: ~p"/sign-in")
        end
      end

      @doc """
      A mail's link (the pack's `link/2` hook): `"invitation"` or
      `"password_reset"`. In the hooks: `def link(kind, token), do:
      #{web}.AccountController.link(kind, token)`.
      """
      def link("invitation", token), do: url(~p"/invitation/\#{token}")
      def link("password_reset", token), do: url(~p"/reset/\#{token}")
    '''
  end

  @doc "The account pages."
  def html(web, pages) do
    ~s'''
    defmodule #{web}.AccountHTML do
      @moduledoc "The account pages. Yours."
      use #{web}, :html

      alias #{web}.UI
    #{if pages.sign_up?, do: sign_up_html(), else: ""}#{if pages.v2?, do: v2_html(), else: ""}end
    '''
  end

  defp sign_up_html do
    ~S'''

      def sign_up(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Create an account" />
          <UI.notice :if={@error} tone={:alert} id="sign-up-error">{@error}</UI.notice>
          <UI.card>
            <.form for={@form} action={~p"/sign-up"} id="sign-up">
              <UI.field field={@form[:email]} label="Email" input="email" required autocomplete="username" />
              <UI.field field={@form[:password]} label="Password" input="password" required autocomplete="new-password" />
              <UI.button type="submit">Create the account</UI.button>
            </.form>
          </UI.card>
          <p class="mt-4 text-sm text-ink-soft">
            Have one? <.link href={~p"/sign-in"} class="underline">Sign in</.link>
          </p>
        </main>
        """
      end
    '''
  end

  defp v2_html do
    ~S'''

      def invitation(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Accept the invitation" />
          <UI.notice :if={@error} tone={:alert} id="invitation-error">{@error}</UI.notice>
          <UI.card>
            <.form for={@form} action={~p"/invitation/#{@token}"} id="invitation">
              <UI.field field={@form[:password]} label="Choose a password" input="password" required autocomplete="new-password" />
              <UI.button type="submit">Create my account</UI.button>
            </.form>
          </UI.card>
        </main>
        """
      end

      def forgot(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Forgot your password?" />
          <UI.notice :if={@sent} id="reset-sent">
            If that email has an account, a link to set a new password is on its way.
          </UI.notice>
          <UI.card :if={!@sent}>
            <.form for={@form} action={~p"/forgot-password"} id="forgot">
              <UI.field field={@form[:email]} label="Email" input="email" required autocomplete="username" />
              <UI.button type="submit">Send me a link</UI.button>
            </.form>
          </UI.card>
        </main>
        """
      end

      def reset(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm px-4 py-16">
          <UI.header title="Set a new password" />
          <UI.notice :if={@error} tone={:alert} id="reset-error">{@error}</UI.notice>
          <UI.card>
            <.form for={@form} action={~p"/reset/#{@token}"} id="reset">
              <UI.field field={@form[:password]} label="New password" input="password" required autocomplete="new-password" />
              <UI.button type="submit">Set the password</UI.button>
            </.form>
          </UI.card>
        </main>
        """
      end

      def account(assigns) do
        ~H"""
        <main class="mx-auto max-w-sm space-y-6 px-4 py-16">
          <UI.header title="Your account" />
          <UI.flash_group flash={@flash} />
          <UI.notice :if={@error} tone={:alert} id="account-error">{@error}</UI.notice>
          <UI.card>
            <.form for={@form} action={~p"/account/password"} id="change-password">
              <UI.field field={@form[:current_password]} label="Current password" input="password" autocomplete="current-password" />
              <UI.field field={@form[:password]} label="New password" input="password" required autocomplete="new-password" />
              <UI.button type="submit">Change the password</UI.button>
            </.form>
          </UI.card>
          <.form for={%{}} action={~p"/account/sign-out-everywhere"} id="sign-out-everywhere">
            <UI.button type="submit" variant={:ghost}>Sign out on every other device</UI.button>
          </.form>
        </main>
        """
      end
    '''
  end

  @doc "The router's account routes, in the sign-in scope's style."
  def router_block(web, pages) do
    sign_up =
      if pages.sign_up?,
        do: """
            get "/sign-up", AccountController, :sign_up
            post "/sign-up", AccountController, :register
        """,
        else: ""

    v2 =
      if pages.v2?,
        do: """
            get "/invitation/:token", AccountController, :invitation
            post "/invitation/:token", AccountController, :accept
            get "/forgot-password", AccountController, :forgot
            post "/forgot-password", AccountController, :request_reset
            get "/reset/:token", AccountController, :reset
            post "/reset/:token", AccountController, :reset_password
            get "/account", AccountController, :account
            post "/account/password", AccountController, :change_password
            post "/account/sign-out-everywhere", AccountController, :sign_out_everywhere
        """,
        else: ""

    """

      #{router_marker()}: #{web}.AccountController.
      scope "/", #{web} do
        pipe_through :browser

    #{sign_up}#{v2}  end
    """
  end

  @doc "What marks the account routes in the router."
  def router_marker, do: "# A person's account (datumo_auth)"
end
