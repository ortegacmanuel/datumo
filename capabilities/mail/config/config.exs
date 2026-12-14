import Config

# The package's own tests: Swoosh's Test adapter needs no HTTP client.
if config_env() == :test do
  config :swoosh, :api_client, false
end
