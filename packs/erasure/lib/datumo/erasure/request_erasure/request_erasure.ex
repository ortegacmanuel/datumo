defmodule Datumo.Erasure.RequestErasure do
  @moduledoc """
  A person asks to be forgotten: for the `purposes` named, or every purpose
  holding their data when none is. The server fills `received_on`,
  `requested_by` (the actor as the app's identity audits it, a map) and `rules`
  (`Datumo.Erasure.Rules`). The app's `may_request?/2` hook says whether
  the requester may ask for this person; a no is an error, no event.
  """
  use Datumo.Command,
    optional: [:purposes],
    generated: [:received_on, :requested_by, :rules]

  embedded_schema do
    field :subject_id, :string
    field :purposes, {:array, :string}, default: []
    field :received_on, :date
    field :requested_by, :map
    field :rules, {:array, :map}
  end

  def generated(actor),
    do: %{
      received_on: Date.utc_today(),
      requested_by: Datumo.Pack.audit(Datumo.Erasure, actor),
      rules: Datumo.Erasure.Rules.current()
    }

  def changeset(params, generated) do
    changeset = super(params, generated)
    subject = get_field(changeset, :subject_id)

    if changeset.valid? and
         not Datumo.Pack.hook(Datumo.Erasure, :may_request?, [
           get_field(changeset, :requested_by),
           subject
         ]),
       do: add_error(changeset, :subject_id, "may not be asked for by this requester"),
       else: changeset
  end
end
