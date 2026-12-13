# An app that brings the erasure pack in: members who register (account
# data, erased on request) and sign contracts (kept 5 years from signing).
defmodule Host.Events.MemberRegistered do
  @moduledoc false
  @derive {Datumo.Event, type: "MemberRegistered", tags: [:member_id], personal: [:name, :email]}
  defstruct [:member_id, :name, :email]
end

defmodule Host.Events.ContractSigned do
  @moduledoc false
  @derive {Datumo.Event, type: "ContractSigned", tags: [:member_id], personal: [:signer]}
  defstruct [:member_id, :signer, :signed_on]
end

defmodule Host.Register do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field :member_id, :string
    field :name, :string
    field :email, :string
  end
end

defmodule Host.Register.Decider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(c),
    do: Datumo.Query.types(["MemberRegistered"]) |> Datumo.Query.tags(["member:#{c.member_id}"])

  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(_s, _e), do: :registered
  @impl true
  def execute(_c, :registered), do: {:error, :already_registered}

  def execute(c, nil),
    do:
      {:ok, [%Host.Events.MemberRegistered{member_id: c.member_id, name: c.name, email: c.email}]}
end

defmodule Host.SignContract do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field :member_id, :string
    field :signer, :string
    field :signed_on, :date
  end
end

defmodule Host.SignContract.Decider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(_c), do: :none
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(s, _e), do: s
  @impl true
  def execute(c, _),
    do:
      {:ok,
       [
         %Host.Events.ContractSigned{
           member_id: c.member_id,
           signer: c.signer,
           signed_on: c.signed_on
         }
       ]}
end

defmodule Host.Member do
  @moduledoc false
  @behaviour Datumo.StateView

  @impl true
  def args(%{"member_id" => id}), do: id
  def args(_), do: nil
  @impl true
  def query(id),
    do: Datumo.Query.types(["MemberRegistered"]) |> Datumo.Query.tags(["member:#{id}"])

  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(_s, %{"event_data" => d}), do: d
end

defmodule Host.Signers do
  @moduledoc false
  # Contracts must stay readable to the app while their period runs.
  @behaviour Datumo.StateView

  @impl true
  def args(%{"member_id" => id}), do: id
  def args(_), do: nil
  @impl true
  def query(id), do: Datumo.Query.types(["ContractSigned"]) |> Datumo.Query.tags(["member:#{id}"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(signers, %{"event_data" => %{"signer" => s}}), do: signers ++ [s]
end

defmodule Host.Identity do
  @moduledoc false
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{role: role}, access), do: role == access
  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{id: id, role: role}), do: %{"id" => id, "role" => to_string(role)}
end

defmodule Host.Packs.Erasure do
  @moduledoc false
  # A member may ask for themselves; an admin for anyone.
  def may_request?(%{"role" => "admin"}, _subject), do: true
  def may_request?(%{"id" => id}, subject), do: id == subject
  def may_request?(_requested_by, _subject), do: false

  def notify_subject(row) do
    if pid = :persistent_term.get({__MODULE__, :test}, nil), do: send(pid, {:told, row})
    :ok
  end

  def notify_recipients(row) do
    if pid = :persistent_term.get({__MODULE__, :test}, nil), do: send(pid, {:notified, row})
    :ok
  end
end

defmodule Host.Model do
  @moduledoc false
  use Datumo.Model, name: "Host", identity: Host.Identity

  pack Datumo.Erasure,
    version: 3,
    hooks: Host.Packs.Erasure,
    subject: :member_id,
    labels: [chapter: "Datos personales", "Request erasure": "Olvidar a la persona"],
    access: [
      "Request erasure": :member,
      "Record erasure request": :admin,
      "Erasure record": :admin,
      "Personal data held": :member
    ]

  personal_purposes do
    purpose :account, erase: :on_request
    purpose :contracts, retain: {5, :years}, from: :signed_on, ground: "Commercial code: 5 years"
  end

  chapter "Members" do
    state_change "Register" do
      command Host.Register, fields: [member_id: :string, name: :string, email: :string]
      decider Host.Register.Decider

      event Host.Events.MemberRegistered,
        fields: [member_id: :string, name: :string, email: :string],
        tags: [:member_id],
        personal: [
          name: [subject: :member_id, purpose: :account],
          email: [subject: :member_id, purpose: :account]
        ]

      access :member
    end

    state_change "Sign contract" do
      command Host.SignContract, fields: [member_id: :string, signer: :string, signed_on: :date]
      decider Host.SignContract.Decider

      event Host.Events.ContractSigned,
        fields: [member_id: :string, signer: :string, signed_on: :date],
        tags: [:member_id],
        personal: [signer: [subject: :member_id, purpose: :contracts]]

      access :member
    end

    state_view "Contract signers" do
      read_model Host.Signers, reads_purposes: [:contracts]
      reads Host.Events.ContractSigned
      access :admin
    end

    state_view "Member" do
      read_model Host.Member
      reads Host.Events.MemberRegistered
      access :member
    end
  end
end
