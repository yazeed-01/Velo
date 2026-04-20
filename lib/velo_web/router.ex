defmodule VeloWeb.Router do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {VeloWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  scope "/" do
    pipe_through :api

    get "/health", VeloWeb.HealthController, :health
    get "/ready", VeloWeb.HealthController, :ready
  end

  scope "/" do
    pipe_through :browser

    live "/dashboard", VeloWeb.DashboardLive, :index
  end
end