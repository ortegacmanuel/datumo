# A tiny app that mails a reminder for each one owed, for Datumo.MailTest.
defmodule Reminders.ReminderOwed do
  @moduledoc false
  @derive {Datumo.Event, type: "ReminderOwed", tags: [reminder: [:id]]}
  defstruct [:id, :to]
end

defmodule Reminders.ReminderSent do
  @moduledoc false
  @derive {Datumo.Event, type: "ReminderSent", tags: [reminder: [:id]]}
  defstruct [:id, :provider_id]
end

defmodule Reminders.OweReminder do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field(:id, :string)
    field(:to, :string)
  end
end

defmodule Reminders.MarkSent do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field(:id, :string)
    field(:provider_id, :string)
  end
end

defmodule Reminders.OweDecider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["ReminderOwed"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(s, _e), do: s
  @impl true
  def execute(%Reminders.OweReminder{id: id, to: to}, _),
    do: {:ok, [%Reminders.ReminderOwed{id: id, to: to}]}
end

defmodule Reminders.SentDecider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(%Reminders.MarkSent{id: id}),
    do: Datumo.Query.types(["ReminderSent"]) |> Datumo.Query.tags(["reminder:#{id}"])

  @impl true
  def initial_state, do: false
  @impl true
  def apply_event(_s, _e), do: true
  @impl true
  def execute(_cmd, true), do: {:error, :already_sent}

  def execute(%Reminders.MarkSent{} = c, false),
    do: {:ok, [%Reminders.ReminderSent{id: c.id, provider_id: c.provider_id}]}
end

defmodule Reminders.Owed do
  @moduledoc false
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["ReminderOwed", "ReminderSent"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(rows, %{"event_type" => "ReminderOwed", "event_data" => d}),
    do: rows ++ [%{id: d["id"], to: d["to"]}]

  def apply_event(rows, %{"event_type" => "ReminderSent", "event_data" => d}),
    do: Enum.reject(rows, &(&1.id == d["id"]))
end

defmodule Reminders.Sender do
  @moduledoc false
  use Datumo.Processor

  @impl true
  def key(row), do: row.id

  @impl true
  def work(row) do
    email =
      Swoosh.Email.new(
        to: row.to,
        subject: "A reminder",
        text_body: "Open https://app.example.com/r/#{row.id}/done to see it."
      )

    case Datumo.Mail.deliver(email, idempotency_key: "reminder/#{row.id}") do
      {:ok, provider_id} ->
        Reminders.MarkSent.new(%{id: row.id, provider_id: provider_id || "test"})

      {:error, _kind, reason} ->
        {:error, reason}
    end
  end
end

defmodule Reminders.Model do
  @moduledoc false
  use Datumo.Model, name: "Reminders", store: {:persistent_term, :get, [{Reminders, :store}, nil]}

  chapter "Reminders" do
    state_change "Owe reminder" do
      command Reminders.OweReminder
      decider Reminders.OweDecider
      produces Reminders.ReminderOwed
    end

    state_view "Reminders owed" do
      read_model Reminders.Owed
      reads [Reminders.ReminderOwed, Reminders.ReminderSent]
    end

    automation "Send reminder" do
      processor Reminders.Sender, name: "Sender"
      todo "Reminders owed"
      command Reminders.MarkSent
      decider Reminders.SentDecider
      produces Reminders.ReminderSent
    end
  end
end
