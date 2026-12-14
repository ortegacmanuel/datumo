defmodule Datumo.Mail do
  @moduledoc """
  Sends an e-mail, and nothing more: a Datumo capability (`Datumo.Capability`)
  over Swoosh's adapters. Deciding that a mail is owed is the model's: an
  event says so, a to-do view lists what's owed, and an automation's `work/1`
  builds the mail and hands it here. An app's slices and a pack's use it the
  same way.

      def work(row) do
        email = MyApp.Emails.reminder(row)

        case Datumo.Mail.deliver(email, idempotency_key: "reminder/\#{row.id}") do
          {:ok, provider_id} -> SendReminder.new(%{id: row.id, provider_id: provider_id})
          {:error, :permanent, reason} -> GiveUpReminder.new(%{id: row.id, reason: inspect(reason)})
          {:error, :transient, reason} -> {:error, reason}
        end
      end

  A transient error goes back to the processor, which tries the row again
  later (and parks it after `:max_attempts`). A permanent one is a fact for
  the model: record it, and the row leaves the to-do view.

  Call it only from an automation's `work/1`: `mix datumo.check` fails when
  a decider or a view calls it.

  ## Configuration

  `mix datumo.capability.install Datumo.Mail` writes it:

      # config/config.exs
      config :swoosh, :api_client, Swoosh.ApiClient.Req

      # config/dev.exs: mails show at Swoosh's local mailbox
      config :my_app, Datumo.Mail, adapter: Swoosh.Adapters.Local, from: "dev@localhost"

      # config/test.exs: see Datumo.Mail.Test
      config :my_app, Datumo.Mail, adapter: Swoosh.Adapters.Test, from: "test@localhost"
      config :swoosh, :api_client, false

      # config/runtime.exs
      if config_env() == :prod do
        config :my_app, Datumo.Mail,
          adapter: {:env, "MAIL_ADAPTER"},     # lettermint | resend | scaleway | … | none
          api_key: {:env, "MAIL_API_KEY"},
          from: {:env, "MAIL_FROM"},           # "MyApp <hello@notify.example.com>"
          reply_to: {:env, "MAIL_REPLY_TO"},
          daily_cap: 200
      end

  `adapter:` is a Swoosh adapter module or a short name (`lettermint`,
  `resend`, `scaleway`, `postmark`, `brevo`, `zeptomail`, `mailgun`,
  `logger`, `local`), or `none` for off. Every key but Datumo.Mail's own
  (`from`, `reply_to`, `daily_cap`, `dkim`, `return_path`, `api_host`) goes
  to the Swoosh adapter (`api_key`, `domain`, `project_id`…).

  ## What it does for every send

    * Fills `From` and `Reply-To` from the config when the e-mail has none.
    * Passes the idempotency key to the provider (Lettermint, Resend and a
      few others honour it). With a key per owed mail, a retry after a crash
      between the send and the event doesn't send twice.
    * Refuses when mail is off (`adapter: :none`): a drill or a restore never
      sends. That's transient: the rows wait, nothing is lost.
    * Counts the day's sends and refuses past `daily_cap` (default 200): a
      guard on cost and on the sender's reputation. The count lives in
      memory, per node.
    * Never logs an address or a body. Telemetry: `[:datumo, :mail,
      :deliver]` spans, with the adapter and the outcome, no addresses.

  ## Checks

  Preflight refuses to start a provider adapter without an `api_key`, or a
  `from` that isn't an address. Status (`Datumo.Health.status/1`) shows the
  day's count and the last error's kind. On the server,
  `bin/my_app eval 'Datumo.Capability.check(MyApp.Model, send_to: "me@example.com")'`
  checks the sender domain's DNS (DMARC, DKIM, the return path), a TLS
  handshake with the provider's API from this release, and sends a test
  mail.

  ## Data that leaves the system

  The recipient's address, the subject and the body go to the provider,
  which keeps them for its logs (Lettermint: in the EU, for the days its
  plan says). Put no more personal data in a mail than it needs.
  """

  @adapters [
    lettermint: Swoosh.Adapters.Lettermint,
    resend: Swoosh.Adapters.Resend,
    scaleway: Swoosh.Adapters.Scaleway,
    postmark: Swoosh.Adapters.Postmark,
    brevo: Swoosh.Adapters.Brevo,
    zeptomail: Swoosh.Adapters.ZeptoMail,
    mailgun: Swoosh.Adapters.Mailgun,
    logger: Swoosh.Adapters.Logger,
    local: Swoosh.Adapters.Local
  ]

  use Datumo.Capability,
    name: "datumo.mail",
    contract: 1,
    config: [
      adapter: {:adapter, short: @adapters},
      api_key: {:secret, nil},
      from: :address,
      reply_to: {:address, nil},
      daily_cap: {:integer, 200},
      dkim: {:list, []},
      return_path: {:string, nil},
      api_host: {:string, nil}
    ],
    env: [
      MAIL_ADAPTER: {:default, "none"},
      MAIL_API_KEY: :secret,
      MAIL_FROM: :placeholder,
      MAIL_REPLY_TO: :placeholder
    ],
    dev: [adapter: Swoosh.Adapters.Local, from: "dev@localhost"],
    test: [adapter: Swoosh.Adapters.Test, from: "test@localhost"],
    prod: [
      adapter: {:env, "MAIL_ADAPTER"},
      api_key: {:env, "MAIL_API_KEY"},
      from: {:env, "MAIL_FROM"},
      reply_to: {:env, "MAIL_REPLY_TO"},
      daily_cap: 200
    ],
    drill: [MAIL_ADAPTER: "none"],
    also: [
      config: [swoosh: [api_client: Swoosh.ApiClient.Req]],
      test: [swoosh: [api_client: false]]
    ]

  require Logger

  @own [:from, :reply_to, :daily_cap, :dkim, :return_path, :api_host]
  # Adapters that send nowhere: no key, no HTTP client.
  @local [Swoosh.Adapters.Local, Swoosh.Adapters.Test, Swoosh.Adapters.Logger]

  @type result :: {:ok, String.t() | nil} | {:error, :transient | :permanent, term()}

  @doc """
  Sends `email`. Options: `:idempotency_key`, and any config key to override
  (tests).
  """
  @spec deliver(Swoosh.Email.t(), keyword()) :: result()
  def deliver(%Swoosh.Email{} = email, opts \\ []) do
    {key, overrides} = Keyword.pop(opts, :idempotency_key)
    config = Keyword.merge(Datumo.Capability.config(__MODULE__) || [], overrides)
    meta = %{adapter: config[:adapter]}

    :telemetry.span([:datumo, :mail, :deliver], meta, fn ->
      result = send_it(email, key, config)
      remember(result)
      {result, Map.put(meta, :outcome, outcome(result))}
    end)
  end

  defp send_it(email, key, config) do
    with :ok <- on(config),
         {:ok, email} <- complete(email, config),
         :ok <- count(config) do
      email =
        if key, do: Swoosh.Email.put_provider_option(email, :idempotency_key, key), else: email

      try do
        email |> Swoosh.Mailer.deliver(adapter_config(config)) |> result() |> scrub(config)
      rescue
        error -> scrub({:error, :transient, Exception.message(error)}, config)
      end
    end
  end

  @doc """
  The `From` of the config as `{name, address}`: from a tuple, a string like
  `"NAMU <acceso@notify.namupartner.com>"`, or a bare address.
  """
  def from(config), do: parse_address(config[:from])

  @doc "The sender's domain: the part after `@` in `from/1`."
  def sender_domain(config) do
    case from(config) do
      {_name, address} -> address |> String.split("@") |> List.last() |> String.downcase()
      nil -> nil
    end
  end

  ## The capability's callbacks

  @impl Datumo.Capability
  def enabled?(config), do: config[:adapter] not in [nil, :none]

  @impl Datumo.Capability
  def preflight(config) do
    adapter = config[:adapter]

    key =
      if adapter not in @local and config[:api_key] in [nil, ""],
        do: [{:error, "#{inspect(adapter)} needs an api_key (MAIL_API_KEY)"}],
        else: []

    from =
      case from(config) do
        {_, address} ->
          if String.contains?(address, "@"),
            do: [],
            else: [{:error, "from: #{inspect(config[:from])} isn't an address (MAIL_FROM)"}]

        nil ->
          []
      end

    key ++ from
  end

  @impl Datumo.Capability
  def status(config) do
    %{
      sent_today: sent_today(),
      daily_cap: config[:daily_cap],
      last_error: :persistent_term.get({__MODULE__, :last_error}, nil)
    }
  end

  @impl Datumo.Capability
  def checks(config, opts) do
    base = [
      {"on (#{inspect(config[:adapter])})", on_check(config)},
      {"from #{inspect(config[:from])}",
       if(from(config), do: :ok, else: {:error, "set from: (MAIL_FROM)"})}
    ]

    if enabled?(config) and from(config) do
      domain = sender_domain(config)

      base ++
        [
          {"HTTP client", client_check(config[:adapter])},
          {"DMARC _dmarc.#{domain}", dmarc_check(domain)}
        ] ++
        dkim_checks(config, domain) ++
        return_path_check(config) ++
        [{"TLS to #{api_host(config) || "the provider"}", tls_check(api_host(config))}] ++
        send_check(config, opts[:send_to])
    else
      base
    end
  end

  @impl Datumo.Capability
  def instructions(config) do
    case sender_domain(config) do
      nil ->
        ["Set MAIL_FROM to the sender, on a subdomain only for this app's mail"]

      domain ->
        [
          "In the provider, add the sender domain #{domain} and the DNS records it gives (DKIM, the return path)",
          "Add a DMARC record: _dmarc.#{domain} TXT \"v=DMARC1; p=none; rua=mailto:…\"",
          "Then: bin/<app> eval 'Datumo.Capability.check(<App>.Model, send_to: \"you@example.com\")'"
        ]
    end
  end

  ## Sending

  defp on(config),
    do: if(enabled?(config), do: :ok, else: {:error, :transient, :mail_off})

  defp complete(email, config) do
    email =
      case {email.from, from(config)} do
        {nil, nil} -> email
        {nil, from} -> Swoosh.Email.from(email, from)
        _ -> email
      end

    email =
      case {email.reply_to, parse_address(config[:reply_to])} do
        {nil, nil} -> email
        {nil, reply_to} -> Swoosh.Email.reply_to(email, reply_to)
        _ -> email
      end

    if email.from, do: {:ok, email}, else: {:error, :transient, :from_not_set}
  end

  defp count(config) do
    cap = config[:daily_cap] || 200

    if :atomics.add_get(counter(), 1, 1) > cap do
      :atomics.sub(counter(), 1, 1)
      Logger.warning("Datumo.Mail: the daily cap (#{cap}) is reached; sends wait until tomorrow")
      {:error, :transient, :daily_cap}
    else
      :ok
    end
  end

  defp counter do
    today = Date.utc_today()

    case :persistent_term.get({__MODULE__, :day}, nil) do
      {^today, counter} ->
        counter

      _ ->
        counter = :atomics.new(1, [])
        :persistent_term.put({__MODULE__, :day}, {today, counter})
        counter
    end
  end

  defp sent_today do
    case :persistent_term.get({__MODULE__, :day}, nil) do
      {day, counter} -> if day == Date.utc_today(), do: :atomics.get(counter, 1), else: 0
      nil -> 0
    end
  end

  # The kind and the time of the last error, for status: never the reason,
  # which may quote an address.
  defp remember({:error, kind, reason}) when reason not in [:mail_off, :daily_cap] do
    entry = %{kind: kind, at: DateTime.utc_now() |> DateTime.truncate(:second)}
    :persistent_term.put({__MODULE__, :last_error}, entry)
  end

  defp remember(_result), do: :ok

  defp outcome({:ok, _}), do: :ok
  defp outcome({:error, kind, _}), do: kind

  @doc false
  # Each provider names its key differently; the app's config says
  # `api_key` for all of them.
  @key_names %{
    Swoosh.Adapters.Lettermint => :api_token,
    Swoosh.Adapters.Scaleway => :secret_key
  }

  @doc false
  # The config Swoosh's adapter gets: Datumo.Mail's own keys dropped, the key
  # under the name the adapter reads.
  def adapter_config(config) do
    config = Keyword.drop(config, @own)

    case {Map.get(@key_names, config[:adapter]), config[:api_key]} do
      {nil, _} -> config
      {_, nil} -> config
      {name, key} -> config |> Keyword.delete(:api_key) |> Keyword.put_new(name, key)
    end
  end

  # An adapter's error may print its config, the key in it: never let it
  # out of here (logs, the processor's parking, a test's output).
  defp scrub({:error, kind, reason}, config) do
    secrets =
      for k <- [:api_key | Map.values(@key_names)], v = config[k], is_binary(v), v != "", do: v

    text = if is_binary(reason), do: reason, else: inspect(reason)

    if Enum.any?(secrets, &String.contains?(text, &1)),
      do: {:error, kind, Enum.reduce(secrets, text, &String.replace(&2, &1, "[redacted]"))},
      else: {:error, kind, reason}
  end

  defp scrub(result, _config), do: result

  def result({:ok, %{id: id}}), do: {:ok, id}
  def result({:ok, _}), do: {:ok, nil}
  def result({:error, reason}), do: {:error, kind(reason), reason}

  # A 4xx the provider means (a bad address, a refused message) is
  # permanent. Auth, an idempotency key in flight, throttling and the rest
  # wait: time or configuration fixes them.
  defp kind({code, _body})
       when is_integer(code) and code in 400..499 and
              code not in [401, 403, 408, 409, 425, 429],
       do: :permanent

  defp kind(_), do: :transient

  ## Checks

  defp on_check(config) do
    if enabled?(config),
      do: :ok,
      else: {:error, "the adapter is #{inspect(config[:adapter])}: nothing is sent"}
  end

  defp client_check(adapter) when adapter in @local, do: {:skip, "#{inspect(adapter)} needs none"}

  defp client_check(_adapter) do
    case Application.get_env(:swoosh, :api_client) do
      false ->
        {:error, "config :swoosh, :api_client is false"}

      client ->
        if Code.ensure_loaded?(client) and client_ready?(client),
          do: :ok,
          else: {:error, "#{inspect(client)} isn't available"}
    end
  end

  defp client_ready?(Swoosh.ApiClient.Req), do: Code.ensure_loaded?(Req)
  defp client_ready?(Swoosh.ApiClient.Hackney), do: Code.ensure_loaded?(:hackney)
  defp client_ready?(Swoosh.ApiClient.Finch), do: Code.ensure_loaded?(Finch)
  defp client_ready?(_), do: true

  defp dmarc_check(domain), do: dmarc(domain, &txt/1)

  @doc false
  # The sender domain's DMARC record or, as receivers do, its parent's:
  # notify.example.com is covered by _dmarc.example.com (its `sp=`, or `p=`).
  def dmarc(domain, txt) do
    candidates =
      domain
      |> String.split(".")
      |> then(fn labels -> for n <- length(labels)..2//-1, do: Enum.take(labels, -n) end)
      |> Enum.map(&Enum.join(&1, "."))

    if Enum.any?(candidates, fn name ->
         Enum.any?(txt.("_dmarc." <> name), &String.starts_with?(&1, "v=DMARC1"))
       end),
       do: :ok,
       else: {:error, "no DMARC record"}
  end

  defp dkim_checks(config, domain) do
    case List.wrap(
           if(config[:dkim] in [nil, []], do: default_dkim(config[:adapter]), else: config[:dkim])
         ) do
      [] ->
        [{"DKIM", {:skip, "set dkim: [selectors] (from the provider's dashboard) to check it"}}]

      selectors ->
        for s <- selectors do
          name = "#{s}._domainkey.#{domain}"

          {"DKIM #{name}",
           if(txt(name) != [] or cname(name) != [], do: :ok, else: {:error, "no record"})}
        end
    end
  end

  defp return_path_check(config) do
    case config[:return_path] do
      nil ->
        []

      host ->
        ok = Enum.any?(txt(host), &String.starts_with?(&1, "v=spf1")) or cname(host) != []
        [{"return path #{host}", if(ok, do: :ok, else: {:error, "no SPF or CNAME record"})}]
    end
  end

  defp default_dkim(Swoosh.Adapters.Resend), do: ["resend"]
  defp default_dkim(Swoosh.Adapters.Lettermint), do: ["lm1", "lm2"]
  defp default_dkim(_), do: []

  @hosts %{
    Swoosh.Adapters.Lettermint => "api.lettermint.co",
    Swoosh.Adapters.Resend => "api.resend.com",
    Swoosh.Adapters.Scaleway => "api.scaleway.com",
    Swoosh.Adapters.Postmark => "api.postmarkapp.com",
    Swoosh.Adapters.Brevo => "api.brevo.com",
    Swoosh.Adapters.ZeptoMail => "api.zeptomail.eu",
    Swoosh.Adapters.Mailgun => "api.eu.mailgun.net"
  }

  defp api_host(config) do
    cond do
      config[:api_host] -> config[:api_host]
      config[:base_url] -> URI.parse(config[:base_url]).host
      true -> @hosts[config[:adapter]]
    end
  end

  defp tls_check(nil), do: {:skip, "set api_host: to check it"}

  defp tls_check(host) do
    {:ok, _} = Application.ensure_all_started(:ssl)

    opts = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(host),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    case :ssl.connect(String.to_charlist(host), 443, opts, 10_000) do
      {:ok, socket} ->
        :ssl.close(socket)
        :ok

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  defp send_check(_config, nil),
    do: [{"test send", {:skip, "pass send_to: an address to send one"}}]

  defp send_check(config, to) do
    email =
      Swoosh.Email.new(
        to: to,
        subject: "Datumo.Mail check",
        text_body: "This server can send mail (#{sender_domain(config)})."
      )

    outcome =
      case deliver(email, config) do
        {:ok, _id} -> :ok
        {:error, kind, reason} -> {:error, "#{kind}: #{inspect(reason)}"}
      end

    [{"test send", outcome}]
  end

  defp txt(name) do
    for record <- :inet_res.lookup(String.to_charlist(name), :in, :txt),
        do: record |> Enum.map(&to_string/1) |> Enum.join()
  end

  defp cname(name), do: :inet_res.lookup(String.to_charlist(name), :in, :cname)

  ## Addresses

  @doc false
  def parse_address(nil), do: nil
  def parse_address(""), do: nil
  def parse_address({name, address}), do: {name, address}

  def parse_address(text) when is_binary(text) do
    case Regex.run(~r/^\s*(.*?)\s*<([^>]+)>\s*$/, text) do
      [_, name, address] -> {String.trim(name, "\""), String.trim(address)}
      nil -> {"", String.trim(text)}
    end
  end
end
