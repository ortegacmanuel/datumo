# Events with personal fields, for Datumo.ModelPersonalTest. Here, not in
# the test, so the protocols consolidate with them.
defmodule Datumo.Personal.Test.UserRegistered do
  @moduledoc false
  @derive {Datumo.Event, type: "UserRegistered", tags: [:user_id], personal: [:name, :email]}
  defstruct [:user_id, :name, :email, :born_on]
end

defmodule Datumo.Personal.Test.NoDerive do
  @moduledoc false
  @derive {Datumo.Event, type: "NoDerive", tags: [:user_id]}
  defstruct [:user_id, :email]
end

# A one-slice app with personal data, for Datumo.Store.Personal's tests.
defmodule Datumo.Personal.Test.Register do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field(:user_id, :string)
    field(:name, :string)
    field(:email, :string)
  end
end

defmodule Datumo.Personal.Test.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Personal.Test.{Register, UserRegistered}

  @impl true
  def query(%Register{user_id: id}), do: Datumo.Query.tags(["user:#{id}"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(_state, %{"event_data" => data}), do: data
  @impl true
  def execute(%Register{} = c, _state),
    do: {:ok, [%UserRegistered{user_id: c.user_id, name: c.name, email: c.email}]}
end

defmodule Datumo.Personal.Test.Emails do
  @moduledoc false
  @behaviour Datumo.StateView

  @impl true
  def query(id), do: Datumo.Query.types(["UserRegistered"]) |> Datumo.Query.tags(["user:#{id}"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(_s, %{"event_data" => %{"email" => email}}), do: email
end

defmodule Datumo.Personal.Test.Model do
  @moduledoc false
  use Datumo.Model, name: "People"

  alias Datumo.Personal.Test, as: T

  chapter "People" do
    state_change "Register" do
      command T.Register
      decider T.Decider

      event T.UserRegistered,
        fields: [user_id: :string, name: :string, email: :string, born_on: :date],
        tags: [:user_id],
        personal: [
          name: [subject: :user_id, purpose: :account],
          email: [subject: :user_id, purpose: :account, unique: true]
        ]
    end

    state_view "Email" do
      read_model T.Emails
      reads T.UserRegistered
    end

    state_view "Email, while restricted" do
      read_model T.Emails, reads_purposes: [:account]
      reads T.UserRegistered
    end
  end

  personal_purposes do
    purpose :account, erase: :on_request
  end
end
