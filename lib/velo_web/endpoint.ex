defmodule VeloWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :velo

  @session_options [
    store: :cookie,
    key: "_velo_key",
    signing_salt: "velo-signing-salt"
  ]

  socket "/socket", VeloWeb.UserSocket,
    websocket: [
      connect_info: [:peer_data, :x_headers, :user_agent, :uri],
      compress: true,
      timeout: 60_000,
      max_frame_size: 1_048_576
    ],
    longpoll: false

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]]

  # Serve Phoenix + LiveView JS directly from deps (no Node/CDN needed).
  plug Plug.Static,
    at: "/deps/phoenix",
    from: :phoenix,
    gzip: false,
    only: ~w(phoenix.js phoenix.min.js)

  plug Plug.Static,
    at: "/deps/live_view",
    from: :phoenix_live_view,
    gzip: false,
    only: ~w(phoenix_live_view.js phoenix_live_view.min.js)

  plug Plug.Static,
    at: "/",
    from: :velo,
    gzip: false,
    only: ~w(assets fonts images favicon.ico robots.txt)

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug VeloWeb.Router
end