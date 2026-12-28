# Used by "mix format"
locals_without_parens = [
  chapter: 2,
  state_change: 2,
  state_view: 2,
  automation: 2,
  repeats: 2,
  repeats: 3,
  command: 1,
  command: 2,
  validates_input: 1,
  decider: 1,
  produces: 1,
  event: 1,
  event: 2,
  read_model: 1,
  read_model: 2,
  reads: 1,
  processor: 2,
  todo: 1,
  todo: 2,
  scenarios: 1,
  produced_elsewhere: 1,
  access: 1,
  screen: 1,
  by: 1,
  status: 1,
  status: 2,
  retired: 2,
  personal_purposes: 1,
  purpose: 2,
  pack: 1,
  pack: 2,
  vocabulary: 1,
  label: 2,
  label: 3,
  message: 2,
  refusals: 1,
  actors: 1,
  actor: 2,
  actor: 3,
  personal_adopted: 2,
  scenario: 2,
  scenario: 3,
  given: 1,
  decide: 1,
  read: 1,
  expect: 1,
  expect: 2
]

[
  # test/fixtures/gen holds the generators' output as an app formats it (Ecto's
  # `field` without parentheses): not formatted with these rules.
  inputs: [
    "{mix,.formatter}.exs",
    "{config,lib}/**/*.{ex,exs}",
    "test/*.exs",
    "test/{datumo,mix,support}/**/*.{ex,exs}"
  ],
  locals_without_parens: locals_without_parens,
  export: [locals_without_parens: locals_without_parens]
]
