<!-- datumo-start -->
## Datumo

This app is built with Datumo: its event model, `lib/<app>/model.ex`, is the
truth, and the code is checked against it. Read
[deps/datumo/usage-rules.md](deps/datumo/usage-rules.md) before changing a
slice; `deps/datumo/usage-rules/` has the details (slices, scenarios,
generators, events). They are the rules of the Datumo version in `mix.lock`.

- Don't edit `model.ex`, a slice's `scenarios.ex`, a command's schema, an
  event's struct or `@derive`. The model changes through the generators
  (`mix datumo.gen.*`, `mix datumo.deprecate`, `mix datumo.retire`); the
  scenarios are the spec, a person's.
- In a slice, write only its leaves: `mix datumo.leaves "<slice>"` lists
  them. A helper goes in its own module in the slice's folder.
- If the slice needs anything else (a field, an event, a file outside its
  folder), stop and say which generator call or decision it needs.
- A view reads only events told above it in `model.ex` (`:left_only`).
  Place new slices with `--after`/`--before`; never reorder to dodge it.
- A slice is done when `mix datumo.done "<slice>"` passes.
<!-- datumo-end -->
