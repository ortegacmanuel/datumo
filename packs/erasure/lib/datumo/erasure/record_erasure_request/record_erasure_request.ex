defmodule Datumo.Erasure.RecordErasureRequest do
  @moduledoc """
  Someone at the controller records a request that came another way (an
  email, a letter, a call) on the day it was received (`received_on`, not
  in the future): the month runs from then (Art. 12(3)), not from when it
  was typed in. Otherwise as "Request erasure": the server fills
  `requested_by` and `rules`, and the app's `may_request?/2` says whether
  the requester may ask for this person.
  """
  use Datumo.Command,
    optional: [:purposes],
    generated: [:requested_by, :rules]

  embedded_schema do
    field :subject_id, :string
    field :purposes, {:array, :string}, default: []
    field :received_on, :date
    field :requested_by, :map
    field :rules, {:array, :map}
  end

  def generated(actor),
    do: %{
      requested_by: Datumo.Pack.audit(Datumo.Erasure, actor),
      rules: Datumo.Erasure.Rules.current()
    }

  def changeset(params, generated) do
    changeset = super(params, generated)
    received = get_field(changeset, :received_on)

    cond do
      not changeset.valid? ->
        changeset

      Date.compare(received, Date.utc_today()) == :gt ->
        add_error(changeset, :received_on, "can't be in the future")

      not Datumo.Pack.hook(Datumo.Erasure, :may_request?, [
        get_field(changeset, :requested_by),
        get_field(changeset, :subject_id)
      ]) ->
        add_error(changeset, :subject_id, "may not be asked for by this requester")

      true ->
        changeset
    end
  end
end
