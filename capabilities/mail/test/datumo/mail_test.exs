defmodule Datumo.MailTest do
  use ExUnit.Case, async: false

  alias Swoosh.Adapters.Test, as: TestAdapter

  @app :datumo_mail
  @config [adapter: TestAdapter, from: "Reminders <hola@notify.example.com>"]

  setup do
    Datumo.Capability.put_app(@app)
    Application.put_env(@app, Datumo.Mail, @config)
    :persistent_term.erase({Datumo.Mail, :day})
    :persistent_term.erase({Datumo.Mail, :last_error})
    System.delete_env("MAIL_ADAPTER")
    on_exit(fn -> Application.delete_env(@app, Datumo.Mail) end)
    :ok
  end

  defp email, do: Swoosh.Email.new(to: "ana@example.com", subject: "Hi", text_body: "Hi")

  describe "deliver/2" do
    test "fills From and Reply-To, and passes the idempotency key" do
      Application.put_env(@app, Datumo.Mail, @config ++ [reply_to: "help@example.com"])

      assert {:ok, nil} = Datumo.Mail.deliver(email(), idempotency_key: "k1")
      assert_received {:email, sent}
      assert sent.from == {"Reminders", "hola@notify.example.com"}
      assert sent.reply_to == {"", "help@example.com"}
      assert sent.provider_options[:idempotency_key] == "k1"
    end

    test "off sends nothing, and it's transient" do
      Application.put_env(@app, Datumo.Mail, adapter: "none")
      assert {:error, :transient, :mail_off} = Datumo.Mail.deliver(email())
      refute_received {:email, _}
    end

    test "a refused message is permanent; auth, throttling and the rest are transient" do
      TestAdapter.fail_next_delivery({422, %{"message" => "bad address"}})
      assert {:error, :permanent, {422, _}} = Datumo.Mail.deliver(email())

      for reason <- [{401, %{}}, {429, %{}}, {500, %{}}, :timeout] do
        TestAdapter.fail_next_delivery(reason)
        assert {:error, :transient, ^reason} = Datumo.Mail.deliver(email())
      end

      assert %{last_error: %{kind: :transient}} =
               Datumo.Mail.status(Datumo.Capability.config(Datumo.Mail))
    end

    test "refuses past the daily cap" do
      Application.put_env(@app, Datumo.Mail, @config ++ [daily_cap: 2])
      assert {:ok, _} = Datumo.Mail.deliver(email())
      assert {:ok, _} = Datumo.Mail.deliver(email())

      ExUnit.CaptureLog.capture_log(fn ->
        assert {:error, :transient, :daily_cap} = Datumo.Mail.deliver(email())
      end)

      assert %{sent_today: 2, daily_cap: 2} =
               Datumo.Mail.status(Datumo.Capability.config(Datumo.Mail))
    end

    test "emits a telemetry span without addresses" do
      ref = :telemetry_test.attach_event_handlers(self(), [[:datumo, :mail, :deliver, :stop]])
      Datumo.Mail.deliver(email())
      assert_received {[:datumo, :mail, :deliver, :stop], ^ref, _measurements, meta}
      assert Map.delete(meta, :telemetry_span_context) == %{adapter: TestAdapter, outcome: :ok}
    end
  end

  describe "config and preflight" do
    test "a short adapter name from the environment" do
      System.put_env("MAIL_ADAPTER", "lettermint")
      Application.put_env(@app, Datumo.Mail, adapter: {:env, "MAIL_ADAPTER"}, from: "a@b.c")
      assert Datumo.Capability.config(Datumo.Mail)[:adapter] == Swoosh.Adapters.Lettermint
      System.delete_env("MAIL_ADAPTER")
    end

    test "a provider without a key, or a from that isn't an address, refuse to start" do
      config = [adapter: Swoosh.Adapters.Lettermint, from: "nobody", api_key: nil]

      assert [{:error, key}, {:error, from}] = Datumo.Mail.preflight(config)
      assert key =~ "needs an api_key"
      assert from =~ "isn't an address"

      assert Datumo.Mail.preflight(
               adapter: Swoosh.Adapters.Lettermint,
               api_key: "k",
               from: "a@b.c"
             ) ==
               []

      assert Datumo.Mail.preflight(adapter: TestAdapter, from: "a@b.c") == []
    end

    test "the app's automation makes it use mail, and its config passes the checks" do
      assert %{Datumo.Mail => who} = Datumo.Capability.used(Reminders.Model)
      assert "Reminders.Sender" in who
      assert Datumo.Capability.problems(Reminders.Model, @app) == []

      Application.delete_env(@app, Datumo.Mail)
      assert [problem] = Datumo.Capability.problems(Reminders.Model, @app)
      assert problem =~ "Datumo.Mail is used"
    end
  end

  describe "Datumo.Mail.Test" do
    setup do
      {:ok, store} = Datumo.Store.Memory.start_link()
      %{store: store}
    end

    test "one pass of the automation, with the mails it sent", %{store: store} do
      {:ok, cmd} = Reminders.OweReminder.new(%{id: "r1", to: "ana@example.com"})
      {:ok, _} = Datumo.Decide.execute(store, Reminders.OweDecider, cmd)

      automation =
        Enum.find(Datumo.App.automations(Reminders.Model), &(&1.name == "Send reminder"))

      {_results, [sent]} = Datumo.Mail.Test.run(automation, store)

      assert sent.to == [{"", "ana@example.com"}]
      assert Datumo.Mail.Test.link(sent, "/r/") == "https://app.example.com/r/r1/done"
      assert Datumo.Mail.Test.token(sent, "/r/") == "r1"

      # Sent: the row left the to-do view, and nothing goes twice.
      assert {_, []} = Datumo.Mail.Test.run(automation, store)
    end

    test "a failed send leaves the row to retry", %{store: store} do
      {:ok, cmd} = Reminders.OweReminder.new(%{id: "r2", to: "ana@example.com"})
      {:ok, _} = Datumo.Decide.execute(store, Reminders.OweDecider, cmd)

      automation =
        Enum.find(Datumo.App.automations(Reminders.Model), &(&1.name == "Send reminder"))

      TestAdapter.fail_next_delivery({503, %{}})
      assert {_, []} = Datumo.Mail.Test.run(automation, store)
      assert {_, [_sent]} = Datumo.Mail.Test.run(automation, store)
    end
  end

  test "DMARC: the sender domain's record, or its parent's, as receivers read it" do
    records = %{
      "_dmarc.example.com" => ["v=DMARC1; p=none"],
      "_dmarc.own.example.com" => ["v=DMARC1; p=reject"]
    }

    txt = &Map.get(records, &1, [])
    assert Datumo.Mail.dmarc("notify.example.com", txt) == :ok
    assert Datumo.Mail.dmarc("own.example.com", txt) == :ok
    assert Datumo.Mail.dmarc("notify.other.org", txt) == {:error, "no DMARC record"}
  end

  test "the key goes under the name each adapter reads, and never out in an error" do
    config = [adapter: Swoosh.Adapters.Lettermint, api_key: "lm_secret_123", from: "a@b.c"]

    assert Enum.sort(Datumo.Mail.adapter_config(config)) ==
             [adapter: Swoosh.Adapters.Lettermint, api_token: "lm_secret_123"]

    assert Datumo.Mail.adapter_config(adapter: Swoosh.Adapters.Resend, api_key: "k") ==
             [adapter: Swoosh.Adapters.Resend, api_key: "k"]

    # Swoosh's adapter raises with its config, the key in it, in the message.
    email = Swoosh.Email.new(to: "x@example.com", subject: "s", text_body: "t")

    assert {:error, :transient, reason} =
             Datumo.Mail.deliver(email,
               adapter: Swoosh.Adapters.Mailgun,
               api_key: "mg_secret_123"
             )

    assert reason =~ "[redacted]"
    refute reason =~ "mg_secret_123"
  end
end
