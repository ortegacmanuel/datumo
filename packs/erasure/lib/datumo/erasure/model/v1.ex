defmodule Datumo.Erasure.Model.V1 do
  @moduledoc """
  The erasure pack's model, version 1. An app brings it in with
  `pack Datumo.Erasure, version: 1, …`; its slices join the app's model as
  `datumo.erasure/<name>`.
  """
  use Datumo.Model, name: "Erasure"

  alias Datumo.Erasure, as: E
  alias Datumo.Erasure.Events

  chapter "Erasure" do
    state_change "Request erasure" do
      command E.RequestErasure,
        fields: [
          subject_id: :string,
          purposes: {:array, :string},
          received_on: :date,
          requested_by: :map,
          rules: {:array, :map}
        ],
        generated: [:received_on, :requested_by, :rules],
        optional: [:purposes]

      decider E.RequestErasure.Decider

      event Events.ErasureRequested,
        fields: [subject_id: :string, purpose: :string, received_on: :date, due_on: :date],
        tags: ["datumo.erasure.subject": [:subject_id]]

      event Events.ErasureDeferred,
        fields: [
          subject_id: :string,
          purpose: :string,
          received_on: :date,
          until: :date,
          ground: :string
        ],
        tags: ["datumo.erasure.subject": [:subject_id]]

      scenarios E.RequestErasure.Scenarios
    end

    state_change "Extend erasure deadline" do
      command E.ExtendErasureDeadline,
        fields: [subject_id: :string, due_on: :date, reason: :string]

      decider E.ExtendErasureDeadline.Decider

      event Events.ErasureExtended,
        fields: [subject_id: :string, due_on: :date, reason: :string],
        tags: ["datumo.erasure.subject": [:subject_id]]

      scenarios E.ExtendErasureDeadline.Scenarios
    end

    state_change "Refuse erasure" do
      command E.RefuseErasure,
        fields: [subject_id: :string, purpose: :string, ground: :string, refused_on: :date],
        generated: [:refused_on]

      decider E.RefuseErasure.Decider

      event Events.ErasureRefused,
        fields: [subject_id: :string, purpose: :string, refused_on: :date, ground: :string],
        tags: ["datumo.erasure.subject": [:subject_id]]

      scenarios E.RefuseErasure.Scenarios
    end

    state_view "Erasures to do" do
      read_model E.ErasuresToDo

      reads [
        Events.ErasureRequested,
        Events.ErasureDeferred,
        Events.ErasureExtended,
        Events.ErasureRefused,
        Events.ErasureCompleted
      ]

      scenarios E.ErasuresToDo.Scenarios
    end

    automation "Erase" do
      processor E.Erase.Processor, name: "Eraser"
      todo "Erasures to do"

      command E.CompleteErasure,
        fields: [subject_id: :string, purpose: :string, completed_on: :date],
        generated: [:completed_on]

      decider E.Erase.Decider

      event Events.ErasureCompleted,
        fields: [subject_id: :string, purpose: :string, completed_on: :date],
        tags: ["datumo.erasure.subject": [:subject_id]]

      scenarios E.Erase.Scenarios
    end

    state_view "Erasure record" do
      read_model E.ErasureRecord

      reads [
        Events.ErasureRequested,
        Events.ErasureDeferred,
        Events.ErasureExtended,
        Events.ErasureRefused,
        Events.ErasureCompleted
      ]

      scenarios E.ErasureRecord.Scenarios
    end
  end
end
