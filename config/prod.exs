import Config

# Compile-time production config only.
# Runtime config (DATABASE_URL, SECRET_KEY_BASE, etc.) lives in runtime.exs.

config :logger, :default_handler,
  level: :info
