import Config

# Cheap hashes in the pack's own tests; an app keeps argon2_elixir's defaults.
if config_env() == :test do
  config :argon2_elixir, t_cost: 1, m_cost: 8
  config :bcrypt_elixir, log_rounds: 4

  # The test host's mail (Datumo.Mail.Test reads what it sends).
  config :datumo_auth, Datumo.Mail, adapter: Swoosh.Adapters.Test, from: "Host <test@localhost>"
  config :swoosh, :api_client, false
end
