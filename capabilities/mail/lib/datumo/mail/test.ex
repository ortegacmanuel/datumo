defmodule Datumo.Mail.Test do
  @moduledoc """
  Helpers for testing the automations that send mail.

  In `config/test.exs` (`mix datumo.capability.install Datumo.Mail` writes it):

      config :my_app, Datumo.Mail, adapter: Swoosh.Adapters.Test, from: "test@localhost"
      config :swoosh, :api_client, false

  `Swoosh.Adapters.Test` hands each mail to the process that sent it (and
  to the processes that started it), so run the automation in the test
  process: `run/2` does one pass with `Datumo.Processor.run_once/2` and
  returns what it sent.

      {results, [email]} = Datumo.Mail.Test.run(MyApp.Model.automation("Send reminder"), store)
      assert email.to == [{"", "ana@example.com"}]
      token = Datumo.Mail.Test.token(email, "/reset/")

  To make the next sends fail, `Swoosh.Adapters.Test.fail_next_delivery/2`
  (a `{status, body}` reason such as `{422, %{}}` is permanent; anything
  else is transient, see `Datumo.Mail`).
  """

  @doc """
  One pass of `automation` (`Datumo.Processor.run_once/2`) in this
  process: `{results, emails}`, the pass's results and the mails it sent,
  oldest first.
  """
  def run(automation, store) do
    flush()
    results = Datumo.Processor.run_once(automation, store)
    {results, flush()}
  end

  @doc "The mails delivered to this process so far, oldest first, taken from its mailbox."
  def flush, do: flush([])

  defp flush(acc) do
    receive do
      {:email, email} -> flush([email | acc])
      {:emails, emails} -> flush(Enum.reverse(emails, acc))
    after
      0 -> Enum.reverse(acc)
    end
  end

  @doc """
  The first link in the mail's text body (or HTML when it has no text)
  whose path contains `marker`, or `nil`.
  """
  def link(email, marker) do
    body = email.text_body || email.html_body || ""

    ~r{https?://[^\s"'<>]+}
    |> Regex.scan(body)
    |> List.flatten()
    |> Enum.find(&String.contains?(&1, marker))
  end

  @doc """
  The token in that link: what follows `marker`, up to the next `/`, `?`
  or `#`. `nil` when there's no such link.
  """
  def token(email, marker) do
    with link when is_binary(link) <- link(email, marker),
         [_, rest] <- String.split(link, marker, parts: 2) do
      rest |> String.split(["/", "?", "#"], parts: 2) |> hd()
    else
      _ -> nil
    end
  end
end
