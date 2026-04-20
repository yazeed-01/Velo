import Config

# When running in Docker, DATABASE_URL is set by docker-compose.
# When running locally, fall back to direct connection settings.
if database_url = System.get_env("DATABASE_URL") do
  config :velo, Velo.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "20"),
    queue_target: 2000,
    queue_interval: 2000
else
  config :velo, Velo.Repo,
    username: "postgres",
    password: "postgres",
    hostname: "localhost",
    database: "velo_dev",
    pool_size: 20,
    queue_target: 2000,
    queue_interval: 2000
end

config :velo, VeloWeb.Endpoint,
  http: [ip: {0, 0, 0, 0}, port: String.to_integer(System.get_env("PORT") || "4000")],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  secret_key_base:
    System.get_env(
      "SECRET_KEY_BASE",
      "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    ),
  watchers: [],
  server: true
