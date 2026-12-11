## Datumo

<%= @title %> is a Datumo app: its event model is code, in
`lib/<%= @app %>/model.ex`, and it's the one source of truth. It starts empty.

    mix setup          # dependencies, and the event store
    mix test           # every scenario of the model, and the architecture rules
    mix datumo.ide     # the model in the browser: view, verify, inspect

A slice comes in through a generator, which writes the model's entry and
the slice's files. What's left are the leaves, the bodies only a person (or
an agent) can write:

    mix datumo.gen.state_change "Add book" --chapter "Lending" \
      --command "AddBook book_id:string title:string" \
      --event "BookAdded book_id:string:tag title:string" \
      --access member
    mix datumo.leaves "Add book"    # what's left to write
    mix datumo.done "Add book"      # done when it passes

Also `mix datumo.gen.state_view`, `mix datumo.gen.automation`, and to change
a slice `mix datumo.gen.event`, `…gen.fields`, `…gen.reads`,
`…gen.scenario`, `mix datumo.deprecate`, `mix datumo.retire`.
<%= if @web or @mcp do %>
The model over HTTP, checked as any caller is (`<%= @mod %>.Identity`):
<%= if @web do %>
  * <%= if @phoenix do %>`/api`<% else %>`http://localhost:4000/`<% end %>: commands and views as JSON (`Datumo.Web`), described at
    `openapi.json`<%= if @phoenix do %>, tried at `/api/docs` in development<% end %>.<% end %><%= if @mcp do %>
  * <%= if @phoenix do %>`/mcp`<% else %>`http://localhost:4001/`<% end %>: the same as MCP tools (`Datumo.MCP`).<% end %>

A caller sends `Authorization: Bearer <token>`; in development the token is
`dev-token` (`config/dev.exs`).
<% end %>
A deployed event never changes: run `mix datumo.freeze` when you deploy, and
CI runs `mix datumo.freeze --check`.
