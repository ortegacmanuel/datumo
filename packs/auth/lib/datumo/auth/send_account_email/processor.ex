defmodule Datumo.Auth.SendAccountEmail.Processor do
  @moduledoc """
  Sends each account mail owed ("Account emails to send"):

    1. reads the account's address ("Account"); an erased one is cancelled,
       nothing sent;
    2. makes the link for an invitation or a reset (`Datumo.Auth.Link`,
       the app's `link/2` hook);
    3. asks the app's `email/2` hook for the mail (`%Swoosh.Email{}`);
    4. sends it through `Datumo.Mail` with the idempotency key
       `datumo.auth/<kind>/<request id>`, so a retry never sends twice;
    5. records it: sent, or cancelled when the provider refuses it for good.

  A transient failure (the provider down, mail off) is tried again later.
  """

  # datumo_mail (and Swoosh with it) is optional: only model version 2 mails,
  # and an app on version 2 has it (`requires:`).
  @compile {:no_warn_undefined, [Datumo.Mail, Swoosh.Email]}
  use Datumo.Processor

  alias Datumo.Auth.{AccountEvents, Link, RecordAccountEmail}

  @impl true
  def todo_args, do: %{now: AccountEvents.now()}

  @impl true
  def key(row), do: {row.request_id, row.kind}

  @impl true
  def work(row) do
    model = Datumo.Pack.app_model(Datumo.Auth)
    account = model.read("datumo.auth/Account", %{account_id: row.account_id}, :system)

    case account && account.email do
      email when is_binary(email) and email != "" -> send_it(row, email)
      _ -> record(row, "cancelled", reason: "erased")
    end
  end

  defp send_it(row, address) do
    link =
      if row.kind in ~w(invitation password_reset),
        do: Datumo.Pack.hook(Datumo.Auth, :link, [row.kind, Link.token(row.request_id)])

    assigns = %{
      to: address,
      link: link,
      expires_at: row.expires_at,
      locale: row.locale,
      account_id: row.account_id
    }

    email =
      case Datumo.Pack.hook(Datumo.Auth, :email, [row.kind, assigns]) do
        %{__struct__: Swoosh.Email, to: []} = e -> Swoosh.Email.to(e, address)
        %{__struct__: Swoosh.Email} = e -> e
      end

    case Datumo.Mail.deliver(email, idempotency_key: "datumo.auth/#{row.kind}/#{row.request_id}") do
      {:ok, id} -> record(row, "sent", provider_id: id)
      {:error, :permanent, reason} -> record(row, "cancelled", reason: describe(reason))
      {:error, :transient, reason} -> {:error, reason}
    end
  end

  defp record(row, outcome, opts) do
    RecordAccountEmail.new(
      %{
        request_id: row.request_id,
        account_id: row.account_id,
        kind: row.kind,
        outcome: outcome,
        provider_id: opts[:provider_id],
        reason: opts[:reason]
      },
      %{at: AccountEvents.now()}
    )
  end

  defp describe(reason) when is_binary(reason), do: String.slice(reason, 0, 200)
  defp describe(reason), do: reason |> inspect() |> String.slice(0, 200)
end
