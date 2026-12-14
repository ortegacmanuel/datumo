# Changelog

## 0.1.0

The first release: sending e-mail as a Datumo capability (Datumo 0.7.58 or
later).

- `Datumo.Mail.deliver/2` over Swoosh's adapters: idempotency key, transient
  and permanent errors, an off switch for drills, a daily cap, telemetry
  spans without addresses.
- Config in the app's env (`config :my_app, Datumo.Mail`), written for dev,
  test and prod by `mix datumo.capability.install Datumo.Mail`; short
  adapter names (`lettermint`, `resend`…) from `MAIL_ADAPTER`.
- Preflight (a provider without a key, a `from` that isn't an address),
  status (the day's count, the last error's kind), operator checks (DNS,
  TLS, a test send) and setup instructions. DMARC is found on the sender
  domain or its parent, as receivers read it; Lettermint's DKIM selectors
  (`lm1`, `lm2`) are checked without config.
- `Datumo.Mail.Test`: one pass of an automation in the test process, with
  the mails it sent; the link and token in a mail.
