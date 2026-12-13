defmodule Datumo.Erasure do
  @moduledoc """
  The right to erasure (GDPR Art. 17) as a Datumo pack, on the personal
  data layer (`Datumo.Store.Personal`). One line in the app's model:

      pack Datumo.Erasure,
        version: 3,
        hooks: Library.Packs.Erasure,
        subject: :member_id,
        access: ["Request erasure": :admin, "Erasure record": :admin]

  Version 3 adds what a screen needs ("Personal data held", "Record
  erasure request", the hook `notify_subject/1`); version 2 restricts a
  deferred purpose's values until they're erased; version 1 doesn't.

  `subject:` is the app's field naming the person (the `subject:` of its
  personal fields). See the README for what the pack does and what stays
  with the app.

  ## Hooks the app writes

    * `may_request?(requested_by, subject_id)`: whether this requester
      may ask for this person. `requested_by` is the actor as the app's
      identity audits it (`audit/1`, a map; `%{"system" => true}` for an
      automation, `%{}` without `audit/1`). A no refuses the command with
      an error on `subject_id`; nothing is recorded.
    * `notify_recipients(%{subject_id:, purpose:})`: tell whoever the app
      gave the data to (Art. 19). `:ok`, or `{:error, reason}` to be tried
      again.
    * `notify_subject(%{subject_id:, purpose:})` (version 3): tell the
      person their data for the purpose is being erased, before it is, so
      the app can still reach them. `:ok`, or `{:error, reason}` to be
      tried again; the values aren't erased until it's `:ok`.
  """
  use Datumo.Pack,
    namespace: "datumo.erasure",
    versions: [
      {1, Datumo.Erasure.Model.V1},
      {2, Datumo.Erasure.Model.V2},
      {3, Datumo.Erasure.Model.V3,
       hooks: [may_request?: 2, notify_recipients: 1, notify_subject: 1]}
    ],
    options: [subject: :atom],
    hooks: [may_request?: 2, notify_recipients: 1]

  alias Datumo.Erasure.Rules

  @doc false
  # `mix datumo.check`: what the pack needs of the app's model.
  def problems(model, %Datumo.Pack.Use{settings: %{subject: subject}}) do
    rules = Rules.of(model, subject)

    if rules == [] do
      ["no personal field of the model has `subject: #{inspect(subject)}`"]
    else
      for rule <- rules,
          rule["retain"],
          %{"type" => type, "tag" => nil} <- rule["holders"],
          do:
            "#{type} holds #{rule["purpose"]} data but #{subject} isn't one of its tags: " <>
              "a deferral counts its period from the request"
    end
  end
end
