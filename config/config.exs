import Config

config :velo,
  ecto_repos: [Velo.Repo],
  vote_broadcast_interval_ms: 250,
  queue_hard_limit: 150_000,
  db_breaker_threshold: 5,
  db_breaker_cooldown_ms: 30_000

config :velo, VeloWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  url: [host: "localhost"],
  render_errors: [
    formats: [json: VeloWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Velo.PubSub,
  live_view: [signing_salt: "velo-live-view-salt"],
  secret_key_base: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

config :velo, Velo.Repo,
  migration_primary_key: [name: :id, type: :bigserial],
  migration_timestamps: [type: :utc_datetime_usec]

config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id, :topic, :entity_id]

import_config "#{config_env()}.exs"
