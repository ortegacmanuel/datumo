defmodule Datumo.Live.Templates do
  @moduledoc false
  # The files `mix datumo.live.install` and `mix datumo.live.gen.page` write
  # into the app. Once written they're the app's: nothing here runs again
  # over them.

  @doc """
  The design tokens for `assets/css/app.css`, leaving out the properties in
  `defined` (an app's own theme: it wins, rather than being overridden by a
  later `@theme`).
  """
  def tokens(defined \\ MapSet.new()) do
    ~S"""

    /* ── The app's design tokens (mix datumo.live.install) ─────────────────
       Yours to change: the pages and components (UI, ModelComponents) use
       only these names, so a new palette, a new font or a new radius here
       restyles every page. Names stay clear of daisyUI's (primary, base-*,
       …), so both can live in one app while you move off it. */
    @theme {
      --color-canvas: #fbfaf8; /* the page */
      --color-panel: #ffffff; /* a card, a table, a form */
      --color-panel-deep: #f2efea; /* the navigation, a table's head */
      --color-line: #e2ddd5; /* borders */

      --color-ink: #2f2d2a; /* text */
      --color-ink-soft: #625d57; /* secondary text, labels */
      --color-ink-faint: #8d8781; /* what's empty, hints */

      --color-brand: #2d6a4f; /* the main action, the current page */
      --color-brand-deep: #1f4d39; /* its hover */
      --color-brand-soft: #e6f2ec; /* done, the current page's background */

      --color-warn: #9a6114; /* asks for your attention */
      --color-warn-soft: #fdf3e3;
      --color-alert: #c0503a; /* refused, invalid */
      --color-alert-deep: #8f3322; /* an error's text: readable on white and on alert-soft */
      --color-alert-soft: #f9e6e0;
      --color-note: #2b5672; /* information */
      --color-note-soft: #e7eef3;

      --font-sans: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
      --font-display: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
      --radius-box: 0.75rem;
      --radius-field: 0.5rem;
    }
    """
    |> String.split("\n")
    |> Enum.reject(&omitted?(&1, defined))
    |> Enum.join("\n")
  end

  defp omitted?(line, defined) do
    case Regex.run(~r/^\s*(--[\w-]+)\s*:/, line) do
      [_, property] -> MapSet.member?(defined, property)
      nil -> false
    end
  end

  @doc "The component contract: the app's own small set of components."
  def ui(web) do
    ~s'''
    defmodule #{web}.UI do
      @moduledoc """
      The app's components: the only ones its pages and `#{web}.ModelComponents`
      use. Written by `mix datumo.live.install`, and yours from then on: change
      how they look here, keep what they take (their attrs and slots), and every
      page follows. They use the design tokens of `assets/css/app.css`
      (`bg-panel`, `text-ink`, `border-line`…); the `learn-styleguide` agent
      skill, if you keep one, describes them.

      Accessibility lives here so no page can lose it: a field's label is tied to
      its input, an invalid input says so (`aria-invalid`) and points at its
      error (`aria-describedby`), a table's headers have a scope.
      """
      use Phoenix.Component

      @doc "A page's title, with what it belongs to above it and actions beside it."
      attr :title, :string, required: true
      attr :kicker, :string, default: nil
      slot :actions

      def header(assigns) do
        ~H"""
        <header class="mb-6 flex flex-wrap items-end justify-between gap-4">
          <div>
            <p :if={@kicker} class="text-sm font-medium text-ink-soft">{@kicker}</p>
            <h1 class="font-display text-2xl font-semibold text-ink">{@title}</h1>
          </div>
          <div :if={@actions != []} class="flex gap-2">{render_slot(@actions)}</div>
        </header>
        """
      end

      @doc "A box on the page."
      attr :class, :any, default: nil
      slot :inner_block, required: true

      def card(assigns) do
        ~H"""
        <section class={["rounded-box border border-line bg-panel p-5 shadow-sm", @class]}>
          {render_slot(@inner_block)}
        </section>
        """
      end

      @doc "A message about the page: `:note`, `:warn`, `:alert` or `:done`."
      attr :tone, :atom, default: :note, values: [:note, :warn, :alert, :done]
      attr :title, :string, default: nil
      attr :id, :string, default: nil
      slot :inner_block

      def notice(assigns) do
        ~H"""
        <div
          id={@id}
          role={if @tone == :alert, do: "alert", else: "status"}
          class={[
            "mb-4 rounded-box border px-4 py-3 text-sm",
            @tone == :note && "border-note/30 bg-note-soft text-note",
            @tone == :warn && "border-warn/30 bg-warn-soft text-warn",
            @tone == :alert && "border-alert/30 bg-alert-soft text-alert-deep",
            @tone == :done && "border-brand/30 bg-brand-soft text-brand-deep"
          ]}
        >
          <p :if={@title} class="font-semibold">{@title}</p>
          {render_slot(@inner_block)}
        </div>
        """
      end

      @doc "What a list shows when there's nothing in it."
      attr :title, :string, required: true
      slot :inner_block

      def empty(assigns) do
        ~H"""
        <div class="rounded-box border border-dashed border-line px-6 py-10 text-center">
          <p class="font-medium text-ink-soft">{@title}</p>
          <div :if={@inner_block != []} class="mt-2 text-sm text-ink-faint">
            {render_slot(@inner_block)}
          </div>
        </div>
        """
      end

      @doc """
      A button, or a link that looks like one when given `navigate`, `patch` or
      `href`. `variant`: `:primary`, `:secondary` or `:ghost`.
      """
      attr :variant, :atom, default: :primary, values: [:primary, :secondary, :ghost]
      attr :type, :string, default: "button"
      attr :navigate, :string, default: nil
      attr :patch, :string, default: nil
      attr :href, :string, default: nil
      attr :disabled, :boolean, default: false
      attr :class, :any, default: nil
      attr :rest, :global, include: ~w(form name value phx-disable-with)
      slot :inner_block, required: true

      def button(assigns) do
        assigns =
          assign(assigns, :classes, [
            "inline-flex items-center justify-center gap-2 rounded-field px-4 py-2 text-sm font-semibold",
            "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand",
            "disabled:cursor-not-allowed disabled:opacity-50",
            assigns.variant == :primary && "bg-brand text-white hover:bg-brand-deep",
            assigns.variant == :secondary &&
              "border border-line bg-panel text-ink hover:bg-panel-deep",
            assigns.variant == :ghost && "text-brand hover:bg-brand-soft",
            assigns.class
          ])

        if assigns.navigate || assigns.patch || assigns.href do
          ~H"""
          <.link navigate={@navigate} patch={@patch} href={@href} class={@classes} {@rest}>
            {render_slot(@inner_block)}
          </.link>
          """
        else
          ~H"""
          <button type={@type} disabled={@disabled} class={@classes} {@rest}>
            {render_slot(@inner_block)}
          </button>
          """
        end
      end

      @doc """
      A form field: its label, its input and its errors (already in words),
      shown once the person has used the field or sent the form.
      `input`: an HTML input type, `"select"` (with `options`) or `"textarea"`.
      """
      attr :field, Phoenix.HTML.FormField, required: true
      attr :label, :string, required: true
      attr :input, :string, default: "text"
      attr :options, :list, default: []
      attr :required, :boolean, default: false
      attr :errors, :list, default: []
      attr :rest, :global, include: ~w(autocomplete placeholder step min max)
      slot :hint

      def field(assigns) do
        assigns =
          assigns
          |> assign(:id, assigns.field.id)
          |> assign(:error_id, assigns.field.id <> "-error")
          |> assign(:invalid, assigns.errors != [] and used_input?(assigns.field))

        ~H"""
        <div class="mb-4">
          <%= if @input == "checkbox" do %>
            <label for={@id} class="flex items-center gap-2 text-sm font-medium text-ink">
              <input type="hidden" name={@field.name} value="false" />
              <input
                type="checkbox"
                id={@id}
                name={@field.name}
                value="true"
                checked={Phoenix.HTML.Form.normalize_value("checkbox", @field.value)}
                aria-invalid={@invalid && "true"}
                aria-describedby={@invalid && @error_id}
                class="size-4 rounded border-line text-brand"
                {@rest}
              />
              {@label}
            </label>
          <% else %>
            <label for={@id} class="mb-1 block text-sm font-medium text-ink">{@label}</label>
            <select
              :if={@input == "select"}
              id={@id}
              name={@field.name}
              required={@required}
              aria-invalid={@invalid && "true"}
              aria-describedby={@invalid && @error_id}
              class={input_class(@invalid)}
              {@rest}
            >
              <option value=""></option>
              {Phoenix.HTML.Form.options_for_select(@options, @field.value)}
            </select>
            <textarea
              :if={@input == "textarea"}
              id={@id}
              name={@field.name}
              required={@required}
              aria-invalid={@invalid && "true"}
              aria-describedby={@invalid && @error_id}
              class={input_class(@invalid)}
              {@rest}
            >{Phoenix.HTML.Form.normalize_value("textarea", @field.value)}</textarea>
            <input
              :if={@input not in ["select", "textarea"]}
              type={@input}
              id={@id}
              name={@field.name}
              value={Phoenix.HTML.Form.normalize_value(@input, @field.value)}
              required={@required}
              aria-invalid={@invalid && "true"}
              aria-describedby={@invalid && @error_id}
              class={input_class(@invalid)}
              {@rest}
            />
          <% end %>
          <p :if={@hint != []} class="mt-1 text-sm text-ink-faint">{render_slot(@hint)}</p>
          <p :if={@invalid} id={@error_id} class="mt-1 text-sm text-alert-deep">
            {Enum.join(@errors, " ")}
          </p>
        </div>
        """
      end

      defp input_class(invalid) do
        [
          "block w-full rounded-field border bg-panel px-3 py-2 text-ink",
          "focus:border-brand focus:outline-none focus:ring-2 focus:ring-brand/20",
          if(invalid, do: "border-alert", else: "border-line")
        ]
      end

      @doc "A table: a `:col` slot per column (`label`), an optional `:action` slot per row."
      attr :id, :string, required: true
      attr :rows, :list, required: true

      slot :col, required: true do
        attr :label, :string
      end

      slot :action

      def table(assigns) do
        ~H"""
        <div class="overflow-x-auto rounded-box border border-line bg-panel">
          <table id={@id} class="w-full text-left text-sm">
            <thead class="bg-panel-deep text-ink-soft">
              <tr>
                <th :for={col <- @col} scope="col" class="px-4 py-2 font-medium">{col[:label]}</th>
                <th :if={@action != []} scope="col" class="px-4 py-2">
                  <span class="sr-only">Actions</span>
                </th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @rows} class="border-t border-line">
                <td :for={col <- @col} class="px-4 py-2 text-ink">{render_slot(col, row)}</td>
                <td :if={@action != []} class="px-4 py-2 text-right">
                  <div class="flex justify-end gap-2">
                    <%= for action <- @action do %>
                      {render_slot(action, row)}
                    <% end %>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        """
      end

      @doc "Facts about one thing: an `:item` slot each (`label`)."
      slot :item, required: true do
        attr :label, :string
      end

      def facts(assigns) do
        ~H"""
        <dl class="grid gap-x-6 gap-y-3 sm:grid-cols-[max-content_1fr]">
          <%= for item <- @item do %>
            <dt class="text-sm font-medium text-ink-soft">{item[:label]}</dt>
            <dd class="text-ink">{render_slot(item)}</dd>
          <% end %>
        </dl>
        """
      end

      @doc "The flash messages."
      attr :flash, :map, required: true

      def flash_group(assigns) do
        ~H"""
        <div aria-live="polite">
          <.notice :if={msg = Phoenix.Flash.get(@flash, :info)} id="flash-info" tone={:done}>
            {msg}
          </.notice>
          <.notice :if={msg = Phoenix.Flash.get(@flash, :error)} id="flash-error" tone={:alert}>
            {msg}
          </.notice>
        </div>
        """
      end

      @doc "The navigation: the model's chapters, each with its pages (`Datumo.Live.nav/3`)."
      attr :nav, :list, required: true
      attr :current, :string, default: nil

      def nav(assigns) do
        ~H"""
        <nav aria-label="Main" class="space-y-6">
          <div :for={chapter <- @nav}>
            <p
              :if={chapter.chapter}
              class="mb-2 px-3 text-xs font-semibold uppercase tracking-wide text-ink-faint"
            >
              {chapter.chapter}
            </p>
            <ul class="space-y-1">
              <li :for={page <- chapter.pages}>
                <.link
                  navigate={page.path}
                  aria-current={page.title == @current && "page"}
                  class={[
                    "block rounded-field px-3 py-1.5 text-sm",
                    if(page.title == @current,
                      do: "bg-brand-soft font-semibold text-brand-deep",
                      else: "text-ink-soft hover:bg-canvas hover:text-ink"
                    )
                  ]}
                >
                  {page.label}
                </.link>
              </li>
            </ul>
          </div>
        </nav>
        """
      end
    end
    '''
  end

  @doc "The components that render what `Datumo.Live` works out from the model."
  def model_components(web) do
    ~s'''
    defmodule #{web}.ModelComponents do
      @moduledoc """
      How a page shows the model: the shell around every page, a state change's
      form and a state view's table or facts. Written by
      `mix datumo.live.install`, yours from then on. The fields, columns, words
      and actions come from the model at runtime (`Datumo.Live`), so a change to
      the model needs no edit here; how they're laid out is decided here, with
      `#{web}.UI`'s components.
      """
      use Phoenix.Component

      alias #{web}.UI

      @doc "Every page: the navigation by chapter, the title, the flash, the content."
      attr :flash, :map, required: true
      attr :datumo, :map, required: true
      slot :inner_block, required: true
      slot :actions

      def shell(assigns) do
        ~H"""
        <div class="min-h-screen bg-canvas font-sans text-ink lg:grid lg:grid-cols-[16rem_1fr]">
          <aside class="border-b border-line bg-panel-deep px-4 py-6 lg:min-h-screen lg:border-b-0 lg:border-r">
            <UI.nav nav={@datumo.nav} current={@datumo.title} />
          </aside>
          <main class="mx-auto w-full max-w-5xl px-6 py-8">
            <UI.header title={@datumo.label} kicker={@datumo.chapter}>
              <:actions>{render_slot(@actions)}</:actions>
            </UI.header>
            <UI.flash_group flash={@flash} />
            <UI.notice :if={not @datumo.allowed?} tone={:alert}>{@datumo.forbidden}</UI.notice>
            <div :if={@datumo.allowed?}>{render_slot(@inner_block)}</div>
          </main>
        </div>
        """
      end

      @doc "A state change's form: its fields, its refusal, its button."
      attr :datumo, :map, required: true
      attr :form, Phoenix.HTML.Form, required: true

      def command_form(assigns) do
        ~H"""
        <UI.card class="max-w-xl">
          <UI.notice :if={@datumo.refusal} id="refusal" tone={:alert}>{@datumo.refusal}</UI.notice>
          <.form for={@form} id="command" phx-change="validate" phx-submit="submit">
            <.inputs fields={@datumo.fields} form={@form} errors={@datumo.errors} />
            <UI.button type="submit" phx-disable-with="…">{@datumo.submit}</UI.button>
          </.form>
        </UI.card>
        """
      end

      @doc """
      A form's fields. An id the page was handed (`carried`: the screen before
      chose it) stays in the form, hidden, unless it's wrong.
      """
      attr :fields, :list, required: true
      attr :form, Phoenix.HTML.Form, required: true
      attr :errors, :map, required: true

      def inputs(assigns) do
        ~H"""
        <%= for f <- @fields do %>
          <%= if Map.get(f, :carried) && Map.get(@errors, f.name, []) == [] do %>
            <input type="hidden" name={@form[f.name].name} value={@form[f.name].value} />
          <% else %>
            <UI.field
              field={@form[f.name]}
              label={f.label}
              input={f.input}
              options={f.options}
              required={f.required}
              errors={Map.get(@errors, f.name, [])}
            />
          <% end %>
        <% end %>
        """
      end

      @doc """
      A screen (`Datumo.Live.Screen`): the page's own actions, its views (each
      with its rows' actions, some run here), a form opened from a row, and
      the forms of its state changes no view leads to.
      """
      attr :datumo, :map, required: true

      def screen(assigns) do
        ~H"""
        <div class="space-y-8">
          <div :if={@datumo.page_actions != []} class="flex flex-wrap gap-2">
            <.act :for={a <- @datumo.page_actions} action={a} row={@datumo.args} />
          </div>
          <UI.card :if={@datumo.open} class="max-w-xl">
            <.screen_form form={@datumo.open} />
            <UI.button variant={:ghost} phx-click="close">×</UI.button>
          </UI.card>
          <section :for={s <- @datumo.sections} id={"section-" <> Datumo.Live.slug(s.title)}>
            <h2 :if={length(@datumo.sections) > 1} class="mb-3 text-lg font-semibold text-ink">
              {s.label}
            </h2>
            <.view datumo={s} />
          </section>
          <UI.card :for={f <- @datumo.forms} class="max-w-xl">
            <h2 :if={length(@datumo.forms) > 1 or @datumo.sections != []} class="mb-3 text-lg font-semibold text-ink">
              {f.label}
            </h2>
            <.screen_form form={f} />
          </UI.card>
        </div>
        """
      end

      attr :form, :map, required: true

      defp screen_form(assigns) do
        ~H"""
        <UI.notice :if={@form.refusal} tone={:alert}>{@form.refusal}</UI.notice>
        <.form
          for={@form.form}
          id={"form-" <> Datumo.Live.slug(@form.title)}
          phx-change="validate"
          phx-submit="submit"
        >
          <input type="hidden" name="slice" value={@form.title} />
          <.inputs fields={@form.fields} form={@form.form} errors={@form.errors} />
          <UI.button type="submit" phx-disable-with="…">{@form.submit}</UI.button>
        </.form>
        """
      end

      # An action: run here when its state change is on this screen, else a link.
      attr :action, :map, required: true
      attr :row, :map, required: true
      attr :variant, :atom, default: :secondary

      defp act(assigns) do
        ~H"""
        <UI.button
          :if={@action[:in_place]}
          variant={@variant}
          phx-click="act"
          phx-value-slice={@action.title}
          phx-value-row={Datumo.Live.Screen.encode(@action, @row)}
        >
          {@action.label}
        </UI.button>
        <UI.button :if={!@action[:in_place]} variant={@variant} navigate={Datumo.Live.link(@action, @row)}>
          {@action.label}
        </UI.button>
        """
      end

      @doc "A state view: a table of its rows, or the facts of its one record."
      attr :datumo, :map, required: true

      def view(assigns) do
        ~H"""
        <UI.notice
          :if={@datumo.refusal}
          id={Datumo.Live.slug(@datumo.title) <> "-refusal"}
          tone={:alert}
        >
          {@datumo.refusal}
        </UI.notice>
        <%= cond do %>
          <% @datumo.refusal -> %>
          <% @datumo.list? and @datumo.rows == [] -> %>
            <UI.empty title={@datumo.empty} />
          <% @datumo.list? -> %>
            <UI.table id={Datumo.Live.slug(@datumo.title) <> "-rows"} rows={@datumo.rows}>
              <:col :let={row} :for={c <- @datumo.columns} label={c.label}>
                {cell(@datumo, c, row)}
              </:col>
              <:action :let={row} :for={a <- @datumo.actions}>
                <.act :if={Datumo.Live.offered?(a, row)} action={a} row={row} variant={:ghost} />
              </:action>
            </UI.table>
          <% @datumo.view == nil -> %>
            <UI.empty title={@datumo.empty} />
          <% true -> %>
            <UI.card>
              <UI.facts>
                <:item :for={c <- @datumo.columns} label={c.label}>
                  {cell(@datumo, c, @datumo.view)}
                </:item>
              </UI.facts>
            </UI.card>
        <% end %>
        """
      end

      # A cell: the page's words for the value (else the model's), or a quiet mark for nothing.
      defp cell(datumo, column, row) do
        value = Datumo.Live.value(row, column.name)

        case Datumo.Live.cell(datumo, column, value) do
          nil -> Phoenix.HTML.raw(~s(<span class="text-ink-faint" aria-label="none">·</span>))
          text -> text
        end
      end
    end
    '''
  end

  @doc "The home: where an actor starts (`Datumo.Live.Home`)."
  def home_page(web, module, model) do
    ~s'''
    defmodule #{module} do
      @moduledoc """
      Where each actor starts, and where it comes back to after a choice:
      the state of things as it sees it (a section per view, each with the
      choices its rows open) and what it may start (the header's buttons).
      Nobody signed in: the app's landing (the `:public` slices). With the
      app's `Datumo.Available` switch on, the buttons are what the actor
      can do now, kept up to date; `show_refused: true` greys out the rest
      (`Datumo.Live.Home`).

      Who it's for and what's on it are the model's: its `actors`, each
      one's `home:` or the default (`Datumo.Live.home/4`). To choose here
      instead, `home/2`:

          def home(_actor, %{actor: :admin} = menu),
            do: %{menu | views: ["…"], actions: ["…"]}

          def home(_actor, menu), do: menu
      """
      use #{web}, :live_view
      use Datumo.Live.Home, model: #{inspect(model)}

      import #{web}.ModelComponents

      @impl true
      def render(assigns) do
        ~H"""
        <.shell flash={@flash} datumo={@datumo}>
          <:actions>
            <#{web}.UI.button :for={a <- @datumo.actions} navigate={Datumo.Live.link(a, %{})}>
              {a.label}
            </#{web}.UI.button>
            <span
              :for={a <- @datumo.refused}
              title={a.says}
              aria-disabled="true"
              class="inline-flex cursor-not-allowed items-center rounded-field border border-line px-4 py-2 text-sm font-semibold text-ink-faint"
            >
              {a.label}
            </span>
          </:actions>
          <div class="space-y-8">
            <#{web}.UI.empty
              :if={@datumo.sections == [] and @datumo.actions == []}
              title={@datumo.nothing}
            />
            <section :for={s <- @datumo.sections} id={"section-" <> Datumo.Live.slug(s.title)}>
              <div class="mb-3 flex items-baseline justify-between gap-4">
                <h2 class="text-lg font-semibold">{s.label}</h2>
                <.link navigate={s.path} class="text-sm text-brand-deep hover:underline">
                  {@datumo.open}
                </.link>
              </div>
              <.view datumo={s} />
            </section>
          </div>
        </.shell>
        """
      end
    end
    '''
  end

  @doc "The router's block for the pages."
  def router_block(web) do
    """

      # The model's pages (datumo_live): who is calling comes from #{web}.Actor.
      scope "/", #{web} do
        pipe_through :browser

        live_session :datumo_live, on_mount: #{web}.Actor do
          # datumo_live pages: mix datumo.live.gen.page adds them here.
        end
      end\
    """
  end

  @doc "The marker the page generator adds routes before."
  def router_marker, do: "# datumo_live pages: mix datumo.live.gen.page adds them here."

  @doc "A page: a thin LiveView over one slice."
  def page(web, module, model, title, kind) do
    body =
      case kind do
        :state_change -> ~s(<.command_form datumo={@datumo} form={@form} />)
        :state_view -> ~s(<.view datumo={@datumo} />)
        :screen -> ~s(<.screen datumo={@datumo} />)
      end

    {what, use} =
      if kind == :screen,
        do: {"screen", "screen: #{inspect(title)}"},
        else: {"page", "slice: #{inspect(title)}"}

    titles =
      if kind == :screen do
        screen = Datumo.Live.screen!(model, title)
        screen.views ++ Enum.map(screen.commands, & &1.title)
      else
        [title]
      end

    words = model |> Datumo.Live.Words.said(titles) |> Datumo.Live.Words.options()

    use_page =
      if words == "",
        do: "use Datumo.Live.Page, model: #{inspect(model)}, #{use}",
        else: "\n  use Datumo.Live.Page,\n    model: #{inspect(model)},\n    #{use}#{words}"

    ~s'''
    defmodule #{module} do
      @moduledoc """
      The #{what} «#{title}» (#{inspect(model)}). Yours: its layout, anything
      special it shows, and its words for its fields (`labels:`, `values:`,
      `Datumo.Live.Words`). Its fields, columns and actions come from the
      model, so a change there needs no edit here. See `Datumo.Live.Page` for
      what it may override.
      """
      use #{web}, :live_view
      #{use_page}

      import #{web}.ModelComponents

      @impl true
      def render(assigns) do
        ~H"""
        <.shell flash={@flash} datumo={@datumo}>
          #{body}
        </.shell>
        """
      end
    end
    '''
    |> String.replace(~r/ +\n/, "\n")
  end
end
