import Config

config :velo, Velo.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "velo_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 5

config :velo, VeloWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  server: false
