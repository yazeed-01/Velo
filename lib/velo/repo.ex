defmodule Velo.Repo do
  use Ecto.Repo,
    otp_app: :velo,
    adapter: Ecto.Adapters.Postgres
end
