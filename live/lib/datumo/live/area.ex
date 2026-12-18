defmodule Datumo.Live.Area do
  @moduledoc """
  The door to an actor's area: an `on_mount` that lets in only the actor the
  area is for, as the model's identity says.

  An actor's area is the router's `live_session` named after it (see
  `mix datumo.live.gen.page`). Its door goes after the `on_mount` that
  assigns `:actor`:

      live_session :admin, on_mount: [MyAppWeb.Actor, {Datumo.Live.Area, :admin}] do
        scope "/admin", MyAppWeb.Pages do
          live "/stock", Stock
        end
      end

  Whoever calls is let in when the model would let them call a slice with
  that access (`access :admin`: `:public` lets everyone in, the identity's
  `allowed?/2` answers the rest), the same check a page's slice makes. The
  door decides who reaches the area; each page still asks the model for its
  own slice.

  Someone else is sent away:

    * signed in as another actor (the identity says `:signed_in`, or they
      are one of the model's declared actors): to the home, with the
      model's `message :area_elsewhere` ("That part is for someone else.");
    * nobody signed in: to the sign-in page, with `message :area_sign_in`
      ("Sign in to continue.").

  The home is the router's `Datumo.Live.Home` page, else `/`; keep it out of
  the area, or the sent-away would be sent back to the door.

  The model is the page's (a `Datumo.Live.Page` or `Datumo.Live.Home`). An
  area that also has the app's own LiveViews names it, and any other
  option, with a tuple:

      {Datumo.Live.Area, {:admin, model: MyApp.Model, sign_in: "/entrar"}}

  `sign_in:` is the sign-in page's path, `/sign-in` (`datumo_auth`'s) by
  default.
  """

  import Phoenix.LiveView, only: [put_flash: 3, redirect: 2]

  alias Datumo.Live
  alias Datumo.Model.Slice

  @doc false
  def on_mount(area, params, session, socket) when is_atom(area),
    do: on_mount({area, []}, params, session, socket)

  def on_mount({area, opts}, _params, _session, socket) when is_atom(area) and is_list(opts) do
    model = opts[:model] || model!(socket.view, area)

    case check(model, area, socket.assigns[:actor]) do
      :ok ->
        {:cont, socket}

      :elsewhere ->
        {:halt,
         socket
         |> put_flash(
           :error,
           Live.words(model, :area_elsewhere, "That part is for someone else.")
         )
         |> redirect(to: Live.pages(socket.router, model)[:home] || "/")}

      :sign_in ->
        {:halt,
         socket
         |> put_flash(:error, Live.words(model, :area_sign_in, "Sign in to continue."))
         |> redirect(to: opts[:sign_in] || "/sign-in")}
    end
  end

  @doc """
  Whether `actor` may enter `area`: `:ok`; `:elsewhere`, signed in as
  someone else; `:sign_in`, nobody. See the moduledoc.
  """
  def check(model, area, actor) do
    identity = model.__datumo_identity__()
    may? = &Datumo.Entry.allowed?(identity, %Slice{access: &1}, actor)

    cond do
      may?.(area) -> :ok
      may?.(:signed_in) or model.menu(actor).homes != [] -> :elsewhere
      true -> :sign_in
    end
  end

  defp model!(view, area) do
    case (Code.ensure_loaded?(view) and function_exported?(view, :__datumo_live__, 0)) &&
           view.__datumo_live__() do
      %{model: model} ->
        model

      _ ->
        raise ArgumentError, """
        #{inspect(view)} isn't a Datumo page, so the door to the #{inspect(area)} \
        area doesn't know the model. Name it:
          {Datumo.Live.Area, {#{inspect(area)}, model: MyApp.Model}}
        """
    end
  end
end
