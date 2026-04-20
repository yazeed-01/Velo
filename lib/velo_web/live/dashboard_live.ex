defmodule VeloWeb.DashboardLive do
  use Phoenix.LiveView

  alias Velo.Aggregation.CounterStore
  alias Velo.Broadcast.StatePublisher
  alias Velo.Capacity.Estimator
  alias Velo.Repo
  alias Velo.SystemMetrics

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Velo.PubSub, StatePublisher.topic())
    end

    defaults = default_hardware()

    {:ok,
     socket
     |> assign(:metrics, default_metrics())
     |> assign(:hardware, defaults)
     |> assign(:capacity, Estimator.recommend(defaults))
     |> assign(:test_scenarios, test_scenarios())
     |> assign(:test_running, false)
     |> assign(:runner_pid, nil)
     |> assign(:active_scenario, nil)
      |> assign(:custom_users, "1000")
      |> assign(:sql_viewer_open, false)
      |> assign(:sql_tables, [])
      |> assign(:sql_selected_table, nil)
      |> assign(:sql_limit, "100")
      |> assign(:sql_columns, [])
      |> assign(:sql_rows, [])
      |> assign(:sql_error, nil)
        |> assign(:sql_query, "")
     |> assign(:db_vote_count, fetch_db_vote_count())
     |> assign(:test_output, [])
     |> assign(:test_status, nil)}
  end

  ## Metrics Events

  @impl true
  def handle_info({:dashboard_snapshot, payload}, socket) do
    {:noreply,
     assign(socket, :metrics, %{
       live_users: payload.connected_users,
       total_votes: payload.total_votes,
       db_rows: payload.db_rows,
       queue_depth: payload.queue_depth,
       ingest_count: payload.ingest_count,
       backpressure_count: payload.backpressure_count,
       flush_failures: payload.flush_failures,
       entities: payload.totals,
       entity_count: payload.entity_count,
       updated_at: payload.at
     })}
  end

  @impl true
  def handle_info({:test_output, data}, socket) do
    output = Enum.take(socket.assigns.test_output ++ [data], -500)
    {:noreply, assign(socket, :test_output, output)}
  end

  @impl true
  def handle_info({:test_done, _code}, %{assigns: %{test_running: false}} = socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_info({:test_done, 0}, socket) do
    {:noreply,
     socket
     |> assign(:test_running, false)
     |> assign(:runner_pid, nil)
     |> assign(:active_scenario, nil)
     |> assign(:test_status, :passed)}
  end

  @impl true
  def handle_info({:test_done, _code}, socket) do
    {:noreply,
     socket
     |> assign(:test_running, false)
     |> assign(:runner_pid, nil)
     |> assign(:active_scenario, nil)
     |> assign(:test_status, :failed)}
  end

  ## Test Runner Events

  @impl true
  def handle_event("run_tests", %{"scenario" => scenario}, socket) do
    if socket.assigns.test_running do
      {:noreply, socket}
    else
      reset_runtime_metrics()
      lv_pid = self()
      {:ok, runner_pid} =
        Task.start(fn ->
          run_scenario(lv_pid, scenario)
        end)

      selected = Enum.find(socket.assigns.test_scenarios, &(&1.id == scenario))
      scenario_label = scenario_label(scenario)
      scenario_description = if selected, do: selected.description, else: "Unknown scenario."

      {:noreply,
       socket
       |> assign(:test_running, true)
       |> assign(:runner_pid, runner_pid)
       |> assign(:active_scenario, scenario)
       |> assign(:metrics, default_metrics())
       |> assign(:test_output, [
         "$ #{scenario_label}\n",
         "What it does: #{scenario_description}\n",
         "Dashboard counters reset.\n\n"
       ])
       |> assign(:test_status, nil)}
    end
  end

  @impl true
  def handle_event("stop_tests", _params, socket) do
    if socket.assigns.test_running and is_pid(socket.assigns.runner_pid) do
      if Process.alive?(socket.assigns.runner_pid) do
        Process.exit(socket.assigns.runner_pid, :kill)
      end

      {:noreply,
       socket
       |> assign(:test_running, false)
       |> assign(:runner_pid, nil)
       |> assign(:active_scenario, nil)
       |> assign(:test_status, :stopped)
       |> assign(:test_output, Enum.take(socket.assigns.test_output ++ ["\nTest stopped by user.\n"], -500))}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("clear_tests", _params, socket) do
    {:noreply,
     socket
     |> assign(:test_output, [])
     |> assign(:test_status, nil)}
  end

  @impl true
  def handle_event("run_custom_test", %{"custom_users" => users_str}, socket) do
    if socket.assigns.test_running do
      {:noreply, socket}
    else
      reset_runtime_metrics()
      users_count = Enum.max([1, parse_int(users_str, 1000)])
      lv_pid = self()
      {:ok, runner_pid} =
        Task.start(fn ->
          run_bulk_user_test(lv_pid, users_count)
        end)

      {:noreply,
       socket
       |> assign(:test_running, true)
       |> assign(:runner_pid, runner_pid)
       |> assign(:active_scenario, "custom")
       |> assign(:custom_users, Integer.to_string(users_count))
       |> assign(:metrics, default_metrics())
       |> assign(:test_output, [
         "$ run_bulk_user_test --users #{users_count}\n",
         "What it does: REAL path test with custom user count.\n",
         "Dashboard counters reset.\n\n"
       ])
       |> assign(:test_status, nil)}
    end
  end

  @impl true
  def handle_event("custom_users_change", %{"custom_users" => users_str}, socket) do
    {:noreply, assign(socket, :custom_users, users_str)}
  end

  @impl true
  def handle_event("hardware_change", %{"hardware" => params}, socket) do
    hardware = normalize_hardware(params)
    {:noreply, assign(socket, :hardware, hardware)}
  end

  @impl true
  def handle_event("estimate_capacity", _params, socket) do
    capacity = Estimator.recommend(socket.assigns.hardware)
    {:noreply, assign(socket, :capacity, capacity)}
  end

  @impl true
  def handle_event("refresh_db_count", _params, socket) do
    {:noreply, assign(socket, :db_vote_count, fetch_db_vote_count())}
  end

  @impl true
  def handle_event("toggle_sql_viewer", _params, socket) do
    if socket.assigns.sql_viewer_open do
      {:noreply, assign(socket, :sql_viewer_open, false)}
    else
      {:noreply,
       socket
       |> assign(:sql_viewer_open, true)
       |> load_sql_viewer()}
    end
  end

  @impl true
  def handle_event("refresh_sql_viewer", _params, socket) do
    {:noreply, load_sql_viewer(socket)}
  end

  @impl true
  def handle_event("sql_query_change", %{"sql_query" => query}, socket) do
    {:noreply, assign(socket, :sql_query, query)}
  end

  @impl true
  def handle_event("run_sql_query", %{"sql_query" => query}, socket) do
    query = String.trim(query || "")

    socket = assign(socket, :sql_query, query)

    case run_read_only_query(query) do
      {:ok, columns, rows} ->
        {:noreply,
         socket
         |> assign(:sql_columns, columns)
         |> assign(:sql_rows, rows)
         |> assign(:sql_error, nil)}

      {:error, reason} ->
        {:noreply, assign(socket, :sql_error, reason)}
    end
  end

  @impl true
  def handle_event("select_sql_table", %{"sql_table" => table}, socket) do
    {:noreply, load_sql_viewer(socket, table: table)}
  end

  @impl true
  def handle_event("sql_limit_change", %{"sql_limit" => limit_str}, socket) do
    limit = parse_int(limit_str, 100) |> min(1_000) |> max(1)

    {:noreply,
     socket
     |> assign(:sql_limit, Integer.to_string(limit))
     |> load_sql_viewer()}
  end

  @impl true
  def handle_event("delete_all_votes", _params, socket) do
    case Ecto.Adapters.SQL.query(Repo, "TRUNCATE TABLE pulse_events_log", []) do
      {:ok, _} ->
        CounterStore.reset()
        SystemMetrics.set_db_rows(0)
        SystemMetrics.set_queue_depth(0)
        SystemMetrics.set_connected_users(0)

        {:noreply,
         socket
         |> assign(:db_vote_count, 0)
         |> assign(:metrics, default_metrics())
         |> assign(:test_output, Enum.take(socket.assigns.test_output ++ ["\nAll votes deleted from DB.\n"], -500))}

      {:error, error} ->
        {:noreply,
         assign(
           socket,
           :test_output,
           Enum.take(socket.assigns.test_output ++ ["\nFailed to delete votes: #{inspect(error)}\n"], -500)
         )}
    end
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <style>
      * { box-sizing: border-box; }
      body { margin: 0; background: #0f1117; color: #e2e8f0; font-family: 'Inter', system-ui, sans-serif; }
      .dashboard { max-width: 1200px; margin: 0 auto; padding: 28px 20px; }
      h1 { font-size: 1.6rem; font-weight: 700; color: #fff; margin: 0 0 4px; }
      .subtitle { color: #64748b; font-size: 0.85rem; margin: 0 0 28px; }
      .section { margin-bottom: 32px; }
      .section-title { font-size: 0.75rem; font-weight: 600; text-transform: uppercase; letter-spacing: .08em; color: #475569; margin: 0 0 12px; }
      .metric-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 12px; }
      .card { background: #1e2433; border: 1px solid #2d3748; border-radius: 10px; padding: 16px; }
      .card-label { font-size: 0.72rem; font-weight: 500; color: #64748b; text-transform: uppercase; letter-spacing: .06em; margin-bottom: 6px; }
      .card-value { font-size: 1.6rem; font-weight: 700; color: #e2e8f0; font-variant-numeric: tabular-nums; }
      .card-value.green { color: #34d399; }
      .card-value.red { color: #f87171; }
      .card-value.yellow { color: #fbbf24; }

      /* Test Runner */
      .test-panel { background: #1e2433; border: 1px solid #2d3748; border-radius: 10px; overflow: hidden; }
      .test-toolbar { display: flex; align-items: center; gap: 10px; padding: 12px 16px; border-bottom: 1px solid #2d3748; }
      .btn { display: inline-flex; align-items: center; gap: 6px; padding: 7px 16px; border-radius: 7px; border: none; font-size: 0.82rem; font-weight: 600; cursor: pointer; transition: opacity .15s; }
      .btn:hover { opacity: .85; }
      .btn:disabled { opacity: .4; cursor: not-allowed; }
      .btn-run { background: #6366f1; color: #fff; }
      .btn-stop { background: #b91c1c; color: #fee2e2; }
      .btn-secondary { background: #334155; color: #cbd5e1; }
      .btn-clear { background: #374151; color: #94a3b8; }
      .test-badge { font-size: 0.75rem; font-weight: 700; padding: 3px 10px; border-radius: 999px; }
      .badge-running { background: #1d4ed8; color: #93c5fd; }
      .badge-passed { background: #065f46; color: #6ee7b7; }
      .badge-failed { background: #7f1d1d; color: #fca5a5; }
      .badge-stopped { background: #92400e; color: #fcd34d; }
      .spinner { display: inline-block; width: 12px; height: 12px; border: 2px solid #6366f1; border-top-color: transparent; border-radius: 50%; animation: spin .7s linear infinite; }
      @keyframes spin { to { transform: rotate(360deg); } }
      .terminal { background: #0d1117; padding: 14px 16px; min-height: 200px; max-height: 400px; overflow-y: auto; font-family: 'JetBrains Mono', 'Fira Mono', monospace; font-size: 0.78rem; line-height: 1.6; white-space: pre-wrap; word-break: break-all; color: #c9d1d9; }
      .terminal-placeholder { color: #374151; }
      .test-help { padding: 10px 16px; border-bottom: 1px solid #2d3748; background: #151b28; }
      .test-help-row { font-size: 0.76rem; color: #94a3b8; margin-bottom: 4px; }
      .test-help-row:last-child { margin-bottom: 0; }
      .test-help-label { color: #e2e8f0; font-weight: 600; margin-right: 6px; }

      /* Capacity */
      .cap-form { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; }
      .cap-form label { display: block; font-size: 0.78rem; color: #64748b; margin-bottom: 4px; }
      .cap-help { display: block; font-size: 0.72rem; color: #94a3b8; margin-top: 4px; line-height: 1.3; }
      .cap-form input { width: 100%; background: #0f1117; border: 1px solid #2d3748; border-radius: 6px; color: #e2e8f0; padding: 7px 10px; font-size: 0.85rem; outline: none; }
      .cap-form input:focus { border-color: #6366f1; }
      .cap-result { background: #0f1117; border: 1px solid #2d3748; border-radius: 8px; padding: 14px 16px; margin-top: 14px; display: flex; gap: 24px; flex-wrap: wrap; }
      .cap-stat { }
      .cap-stat-label { font-size: 0.72rem; color: #64748b; text-transform: uppercase; letter-spacing: .06em; }
      .cap-stat-value { font-size: 1.2rem; font-weight: 700; color: #6366f1; }
      .cap-stat-help { margin-top: 4px; font-size: 0.72rem; color: #94a3b8; max-width: 220px; line-height: 1.3; }

      /* SQL Viewer */
      .sql-toolbar { display: flex; align-items: center; gap: 10px; padding: 12px 16px; border-bottom: 1px solid #2d3748; flex-wrap: wrap; }
      .sql-toolbar select, .sql-toolbar input { background: #0f1117; border: 1px solid #2d3748; border-radius: 6px; color: #e2e8f0; padding: 6px 8px; font-size: 0.8rem; }
      .sql-meta { font-size: 0.76rem; color: #94a3b8; }
      .sql-error { color: #fca5a5; padding: 12px 16px; border-bottom: 1px solid #2d3748; background: #3a1d25; font-size: 0.8rem; }
      .sql-table-wrap { overflow-x: auto; max-height: 420px; overflow-y: auto; }
      .sql-table { width: 100%; border-collapse: collapse; font-family: 'JetBrains Mono', 'Fira Mono', monospace; font-size: 0.76rem; }
      .sql-table th, .sql-table td { border: 1px solid #2d3748; padding: 6px 8px; text-align: left; vertical-align: top; white-space: pre-wrap; word-break: break-word; }
      .sql-table th { position: sticky; top: 0; background: #151b28; color: #cbd5e1; z-index: 1; }
      .sql-empty { padding: 14px 16px; color: #94a3b8; font-size: 0.82rem; }
    </style>

    <div class="dashboard">
      <h1>⚡ Velo Dashboard</h1>
      <p class="subtitle">Real-time event simulation engine · Updated: <%= DateTime.to_string(@metrics.updated_at) %></p>

      <%!-- Metrics --%>
      <div class="section">
        <div class="section-title">Live Metrics</div>
        <div class="metric-grid">
          <div class="card">
            <div class="card-label">Live Users</div>
            <div class="card-value green"><%= format_number(@metrics.live_users) %></div>
          </div>
          <div class="card">
            <div class="card-label">Total Votes</div>
            <div class="card-value"><%= format_number(@metrics.total_votes) %></div>
          </div>
          <div class="card">
            <div class="card-label">DB Rows</div>
            <div class="card-value"><%= format_number(@metrics.db_rows) %></div>
          </div>
          <div class="card">
            <div class="card-label">Queue Depth</div>
            <div class={"card-value #{if @metrics.queue_depth > 10_000, do: "red", else: "green"}"}>
              <%= format_number(@metrics.queue_depth) %>
            </div>
          </div>
          <div class="card">
            <div class="card-label">Ingested</div>
            <div class="card-value"><%= format_number(@metrics.ingest_count) %></div>
          </div>
          <div class="card">
            <div class="card-label">Backpressure</div>
            <div class={"card-value #{if @metrics.backpressure_count > 0, do: "yellow", else: "green"}"}>
              <%= format_number(@metrics.backpressure_count) %>
            </div>
          </div>
          <div class="card">
            <div class="card-label">Flush Failures</div>
            <div class={"card-value #{if @metrics.flush_failures > 0, do: "red", else: "green"}"}>
              <%= @metrics.flush_failures %>
            </div>
          </div>
          <div class="card">
            <div class="card-label">Entities</div>
            <div class="card-value"><%= @metrics.entity_count %></div>
          </div>
        </div>
      </div>

      <%!-- DB Controls --%>
      <div class="section">
        <div class="section-title">Database Votes</div>
        <div class="test-panel">
          <div class="test-toolbar">
            <div class="card-label" style="margin:0;">Current Rows:</div>
            <div class="card-value" style="font-size:1.1rem;"><%= format_number(@db_vote_count) %></div>
            <button class="btn btn-secondary" phx-click="refresh_db_count">
              Refresh DB Count
            </button>
            <button class="btn btn-stop" phx-click="delete_all_votes" disabled={@test_running}>
              Delete All Votes
            </button>
          </div>
        </div>
      </div>

      <%!-- SQL Viewer --%>
      <div class="section">
        <div class="section-title">SQL Viewer</div>
        <div class="test-panel">
          <div class="test-toolbar">
            <button class="btn btn-secondary" phx-click="toggle_sql_viewer">
              <%= if @sql_viewer_open, do: "Hide SQL Viewer", else: "Open SQL Viewer" %>
            </button>
            <form phx-submit="run_sql_query" phx-change="sql_query_change" style="display:inline-flex; align-items:center; gap:6px; margin-left: 8px; flex: 1; min-width: 260px;">
              <input
                type="text"
                name="sql_query"
                value={@sql_query}
                placeholder={sql_count_hint(@sql_selected_table)}
                style="flex: 1; min-width: 260px; background: #0f1117; border: 1px solid #2d3748; border-radius: 6px; color: #e2e8f0; padding: 7px 10px; font-size: 0.8rem;"
              />
              <button type="submit" class="btn btn-secondary">Run SQL</button>
            </form>
          </div>

          <%= if @sql_viewer_open do %>
            <div class="sql-toolbar">
              <form phx-change="select_sql_table" style="display:inline-flex; align-items:center; gap:6px;">
                <label style="font-size:0.78rem; color:#94a3b8;">Table</label>
                <select name="sql_table">
                  <%= for table <- @sql_tables do %>
                    <option value={table} selected={table == @sql_selected_table}><%= table %></option>
                  <% end %>
                </select>
              </form>

              <form phx-change="sql_limit_change" style="display:inline-flex; align-items:center; gap:6px;">
                <label style="font-size:0.78rem; color:#94a3b8;">Rows</label>
                <input type="number" name="sql_limit" min="1" max="1000" value={@sql_limit} style="width:90px;" />
              </form>

              <button class="btn btn-secondary" phx-click="refresh_sql_viewer">Refresh</button>
              <span class="sql-meta">Tables: <%= length(@sql_tables) %></span>
              <%= if @sql_selected_table do %>
                <span class="sql-meta">Columns: <%= length(@sql_columns) %></span>
                <span class="sql-meta">Rows shown: <%= length(@sql_rows) %></span>
              <% end %>
            </div>

            <%= if @sql_error do %>
              <div class="sql-error"><%= @sql_error %></div>
            <% end %>

            <div class="sql-table-wrap">
              <%= cond do %>
                <% @sql_selected_table == nil -> %>
                  <div class="sql-empty">No public tables found.</div>

                <% Enum.empty?(@sql_rows) -> %>
                  <div class="sql-empty">No rows found in <%= @sql_selected_table %>.</div>

                <% true -> %>
                  <table class="sql-table">
                    <thead>
                      <tr>
                        <%= for col <- @sql_columns do %>
                          <th><%= col %></th>
                        <% end %>
                      </tr>
                    </thead>
                    <tbody>
                      <%= for row <- @sql_rows do %>
                        <tr>
                          <%= for cell <- row do %>
                            <td><%= format_sql_value(cell) %></td>
                          <% end %>
                        </tr>
                      <% end %>
                    </tbody>
                  </table>
              <% end %>
            </div>
          <% end %>
        </div>
      </div>

      <%!-- Test Runner --%>
      <div class="section">
        <div class="section-title">Test Runner</div>
        <div class="test-panel">
          <div class="test-toolbar">
            <%= for scenario <- @test_scenarios do %>
              <button
                class={"btn #{if scenario.id == "steady_pipeline", do: "btn-run", else: "btn-secondary"}"}
                phx-click="run_tests"
                phx-value-scenario={scenario.id}
                disabled={@test_running}
              >
                <%= if @test_running do %>
                  <%= scenario.label %>
                <% else %>
                  ▶ <%= scenario.label %>
                <% end %>
              </button>
            <% end %>
            <button class="btn btn-clear" phx-click="clear_tests" id="btn-clear-tests">
              Clear
            </button>
            <button class="btn btn-stop" phx-click="stop_tests" disabled={!@test_running} id="btn-stop-tests">
              ■ Stop
            </button>
            <%= cond do %>
              <% @test_running -> %>
                <span class="test-badge badge-running">running</span>
              <% @test_status == :passed -> %>
                <span class="test-badge badge-passed">✓ PASSED</span>
              <% @test_status == :failed -> %>
                <span class="test-badge badge-failed">✗ FAILED</span>
              <% @test_status == :stopped -> %>
                <span class="test-badge badge-stopped">■ STOPPED</span>
              <% true -> %>
            <% end %>
            <form phx-submit="run_custom_test" phx-change="custom_users_change" style="display:inline-flex; align-items:center; gap:6px; margin-left: auto;">
              <input type="number" name="custom_users" value={@custom_users} min="1" style="width: 120px; background: #0f1117; border: 1px solid #2d3748; border-radius: 6px; color: #e2e8f0; padding: 5px 8px; font-size: 0.8rem;" />
              <button type="submit" class="btn btn-secondary" disabled={@test_running}>
                ▶ Custom Users
              </button>
            </form>
          </div>
          <div class="test-help">
            <%= for scenario <- @test_scenarios do %>
              <div class="test-help-row">
                <span class="test-help-label"><%= scenario.label %></span>
                <%= scenario.description %>
              </div>
            <% end %>
          </div>
          <div class="terminal" id="terminal-output" style="overflow-anchor: none;">
            <%= if Enum.empty?(@test_output) do %>
              <span class="terminal-placeholder">Click "Run Tests" to execute the test suite…</span>
            <% else %>
              <%= Enum.join(@test_output) %>
            <% end %>
          </div>
        </div>
      </div>

      <%!-- Capacity Estimator --%>
      <div class="section">
        <div class="section-title">Capacity Estimator</div>
        <div class="card">
          <form phx-change="hardware_change" phx-submit="estimate_capacity">
            <div class="cap-form">
              <div>
                <label>CPU Cores</label>
                <input type="number" name="hardware[cpu_cores]" value={@hardware.cpu_cores} min="1" />
                <span class="cap-help">Number of CPU cores allocated to this app.</span>
              </div>
              <div>
                <label>RAM (GB)</label>
                <input type="number" step="0.5" name="hardware[ram_gb]" value={@hardware.ram_gb} min="1" />
                <span class="cap-help">Total RAM available for app + runtime in gigabytes.</span>
              </div>
              <div>
                <label>NIC (Gbps)</label>
                <input type="number" step="0.1" name="hardware[nic_gbps]" value={@hardware.nic_gbps} min="0.1" />
                <span class="cap-help">Network interface bandwidth in gigabits per second.</span>
              </div>
              <div>
                <label>Avg Payload (bytes)</label>
                <input type="number" name="hardware[avg_payload_bytes]" value={@hardware.avg_payload_bytes} min="64" />
                <span class="cap-help">Average message size sent/received per event.</span>
              </div>
              <div>
                <label>Msg/sec per socket</label>
                <input type="number" step="0.1" name="hardware[msg_rate_per_socket]" value={@hardware.msg_rate_per_socket} min="0.1" />
                <span class="cap-help">Expected average message rate for each connected socket.</span>
              </div>
            </div>
            <div style="margin-top:12px;">
              <button type="submit" class="btn btn-run">Estimate</button>
            </div>
          </form>
          <div class="cap-result">
            <div class="cap-stat">
              <div class="cap-stat-label">Recommended</div>
              <div class="cap-stat-value"><%= format_number(@capacity.recommended) %></div>
              <div class="cap-stat-help">Balanced estimate of safe concurrent sockets using CPU, RAM, and network safety margins.</div>
            </div>
            <div class="cap-stat">
              <div class="cap-stat-label">Conservative</div>
              <div class="cap-stat-value" style="color:#94a3b8"><%= format_number(@capacity.conservative) %></div>
              <div class="cap-stat-help">Safer target (~70% of recommended) for extra headroom during spikes and noisy neighbors.</div>
            </div>
            <div class="cap-stat">
              <div class="cap-stat-label">Aggressive</div>
              <div class="cap-stat-value" style="color:#f59e0b"><%= format_number(@capacity.aggressive) %></div>
              <div class="cap-stat-help">Higher-risk target (~115% of recommended) that can improve utilization but reduce stability margin.</div>
            </div>
            <div class="cap-stat">
              <div class="cap-stat-label">Limiting Factor</div>
              <div class="cap-stat-value" style="font-size:.9rem; color:#64748b"><%= @capacity.limiting_factor %></div>
              <div class="cap-stat-help">Resource currently capping capacity first: cpu, memory, or network.</div>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  ## Private helpers

  defp run_scenario(lv_pid, "steady_pipeline") do
    run_realistic_test(lv_pid, %{
      name: "Steady Pipeline",
      users: 1_000,
      votes_per_user: 5,
      entities: 5,
      invalid_percent: 0,
      hot_entity_percent: 0,
      interval_ms: 15,
      source: "steady_pipeline"
    })
  end

  defp run_scenario(lv_pid, "repeat_voters") do
    run_realistic_test(lv_pid, %{
      name: "Repeat Voters",
      users: 400,
      votes_per_user: 30,
      entities: 7,
      invalid_percent: 0,
      hot_entity_percent: 0,
      interval_ms: 5,
      source: "repeat_voters"
    })
  end

  defp run_scenario(lv_pid, "hot_entity_skew") do
    run_realistic_test(lv_pid, %{
      name: "Hot Entity Skew",
      users: 1_500,
      votes_per_user: 6,
      entities: 12,
      invalid_percent: 0,
      hot_entity_percent: 90,
      interval_ms: 0,
      source: "hot_entity_skew"
    })
  end

  defp run_scenario(lv_pid, "mixed_bad_payloads") do
    run_realistic_test(lv_pid, %{
      name: "Mixed Bad Payloads",
      users: 1_200,
      votes_per_user: 5,
      entities: 5,
      invalid_percent: 20,
      hot_entity_percent: 0,
      interval_ms: 0,
      source: "mixed_bad_payloads"
    })
  end

  defp run_scenario(lv_pid, "burst_spikes"), do: run_burst_spike_test(lv_pid)
  defp run_scenario(lv_pid, _), do: send(lv_pid, {:test_done, 1})

  defp run_realistic_test(lv_pid, config) do
    try do
      with :ok <- ensure_pipeline_ready() do
        users = config.users
        votes_per_user = config.votes_per_user
        entities = config.entities
        total_attempts = users * votes_per_user
        entity_ids = for i <- 1..entities, do: "candidate_#{i}"
        counters = :counters.new(4, [:write_concurrency])
        start_ms = System.monotonic_time(:millisecond)
        max_concurrency = max(4, System.schedulers_online() * 4)

        send(lv_pid, {:test_output, "Starting #{config.name} realistic test...\n"})
        send(lv_pid, {:test_output, "Users=#{users} Votes/User=#{votes_per_user} Attempts=#{total_attempts}\n"})
        send(lv_pid, {:test_output, "Invalid%=#{config.invalid_percent} HotEntity%=#{config.hot_entity_percent} IntervalMs=#{config.interval_ms}\n"})

        1..users
        |> Task.async_stream(
          fn user_index ->
            run_user_vote_sequence(user_index, config, entity_ids, counters)
          end,
          max_concurrency: max_concurrency,
          timeout: :infinity,
          ordered: false
        )
        |> Stream.run()

        accepted = :counters.get(counters, 1)
        backpressured = :counters.get(counters, 2)
        rejected = :counters.get(counters, 3)
        errors = :counters.get(counters, 4)

        _ = wait_for_db_rows(accepted)

        elapsed_ms = System.monotonic_time(:millisecond) - start_ms
        throughput = if elapsed_ms > 0, do: trunc(accepted / (elapsed_ms / 1_000)), else: 0
        snapshot = Velo.snapshot()

        send(lv_pid, {:test_output, "\n=== #{config.name} Results ===\n"})
        send(lv_pid, {:test_output, "Elapsed: #{elapsed_ms}ms\n"})
        send(lv_pid, {:test_output, "Attempts: #{format_number(total_attempts)}\n"})
        send(lv_pid, {:test_output, "Accepted: #{format_number(accepted)}\n"})
        send(lv_pid, {:test_output, "Rejected (validation): #{format_number(rejected)}\n"})
        send(lv_pid, {:test_output, "Backpressure: #{format_number(backpressured)}\n"})
        send(lv_pid, {:test_output, "Errors: #{format_number(errors)}\n"})
        send(lv_pid, {:test_output, "Throughput (accepted): #{format_number(throughput)} votes/sec\n"})
        send(lv_pid, {:test_output, "Snapshot votes: #{format_number(snapshot.total_votes)}\n"})
        send(lv_pid, {:test_output, "Snapshot db_rows: #{format_number(snapshot.metrics.db_rows)}\n"})
        send(lv_pid, {:test_output, "Snapshot queue_depth: #{format_number(snapshot.metrics.queue_depth)}\n"})
        send(lv_pid, {:test_output, "Snapshot entities: #{format_number(snapshot.entity_count)}\n"})
        send(lv_pid, {:test_done, 0})
      else
        {:error, reason} ->
          send(lv_pid, {:test_output, "\nScenario aborted: pipeline not ready (#{inspect(reason)})\n"})
          send(lv_pid, {:test_done, 1})
      end
    rescue
      error ->
        send(lv_pid, {:test_output, "\nScenario failed: #{Exception.message(error)}\n"})
        send(lv_pid, {:test_done, 1})
    catch
      kind, reason ->
        send(lv_pid, {:test_output, "\nScenario crashed: #{inspect({kind, reason})}\n"})
        send(lv_pid, {:test_done, 1})
    end
  end

  defp run_burst_spike_test(lv_pid) do
    phases = [
      %{name: "Warmup", users: 600, votes_per_user: 2, entities: 6, interval_ms: 30, invalid_percent: 0, hot_entity_percent: 0, source: "burst_warmup"},
      %{name: "Burst#1", users: 2_500, votes_per_user: 2, entities: 6, interval_ms: 0, invalid_percent: 0, hot_entity_percent: 75, source: "burst_spike_1"},
      %{name: "Burst#2", users: 2_500, votes_per_user: 2, entities: 6, interval_ms: 0, invalid_percent: 10, hot_entity_percent: 75, source: "burst_spike_2"}
    ]

    try do
      with :ok <- ensure_pipeline_ready() do
        send(lv_pid, {:test_output, "Starting Burst Spikes scenario (multi-phase) ...\n"})

        Enum.each(phases, fn phase ->
          send(lv_pid, {:test_output, "\n-- Phase: #{phase.name} --\n"})
          run_phase(phase)
          Process.sleep(500)
        end)

        snapshot = Velo.snapshot()
        send(lv_pid, {:test_output, "\n=== Burst Spikes Results ===\n"})
        send(lv_pid, {:test_output, "Snapshot votes: #{format_number(snapshot.total_votes)}\n"})
        send(lv_pid, {:test_output, "Snapshot db_rows: #{format_number(snapshot.metrics.db_rows)}\n"})
        send(lv_pid, {:test_output, "Snapshot queue_depth: #{format_number(snapshot.metrics.queue_depth)}\n"})
        send(lv_pid, {:test_output, "Snapshot flush_failures: #{format_number(snapshot.metrics.flush_failures)}\n"})
        send(lv_pid, {:test_done, 0})
      else
        {:error, reason} ->
          send(lv_pid, {:test_output, "\nBurst scenario aborted: pipeline not ready (#{inspect(reason)})\n"})
          send(lv_pid, {:test_done, 1})
      end
    rescue
      error ->
        send(lv_pid, {:test_output, "\nBurst scenario failed: #{Exception.message(error)}\n"})
        send(lv_pid, {:test_done, 1})
    catch
      kind, reason ->
        send(lv_pid, {:test_output, "\nBurst scenario crashed: #{inspect({kind, reason})}\n"})
        send(lv_pid, {:test_done, 1})
    end
  end

  defp run_phase(phase) do
    entity_ids = for i <- 1..phase.entities, do: "candidate_#{i}"
    counters = :counters.new(4, [:write_concurrency])
    max_concurrency = max(4, System.schedulers_online() * 4)

    1..phase.users
    |> Task.async_stream(
      fn user_index ->
        run_user_vote_sequence(user_index, phase, entity_ids, counters)
      end,
      max_concurrency: max_concurrency,
      timeout: :infinity,
      ordered: false
    )
    |> Stream.run()

    accepted = :counters.get(counters, 1)
    _ = wait_for_db_rows(accepted)
    :ok
  end

  defp run_user_vote_sequence(user_index, config, entity_ids, counters) do
    user_id = "scenario-user-#{user_index}"

    Enum.each(1..config.votes_per_user, fn vote_index ->
      payload = build_vote_payload(config, entity_ids, user_id, user_index, vote_index)

      case Velo.ingest_vote(payload) do
        {:ok, _} -> :counters.add(counters, 1, 1)
        {:error, :backpressure} -> :counters.add(counters, 2, 1)
        {:error, {:missing_fields, _}} -> :counters.add(counters, 3, 1)
        {:error, {:invalid_field, _}} -> :counters.add(counters, 3, 1)
        {:error, _} -> :counters.add(counters, 4, 1)
      end

      if config.interval_ms > 0, do: Process.sleep(config.interval_ms)
    end)
  end

  defp build_vote_payload(config, entity_ids, user_id, user_index, vote_index) do
    entity_id = choose_entity(config, entity_ids, user_index, vote_index)
    invalid? = deterministic_percent(user_index, vote_index) < config.invalid_percent

    if invalid? do
      %{
        user_id: user_id,
        entity_id: "",
        timestamp: "bad-timestamp",
        schema_version: 1,
        payload: %{source: config.source, mode: "invalid"}
      }
    else
      %{
        user_id: user_id,
        entity_id: entity_id,
        timestamp: System.system_time(:millisecond),
        schema_version: 1,
        payload: %{source: config.source, mode: "valid"}
      }
    end
  end

  defp choose_entity(config, entity_ids, user_index, vote_index) do
    if config.hot_entity_percent > 0 and deterministic_percent(user_index * 31, vote_index * 17) < config.hot_entity_percent do
      List.first(entity_ids)
    else
      Enum.at(entity_ids, rem(user_index + vote_index, length(entity_ids)))
    end
  end

  defp deterministic_percent(a, b), do: rem(a * 97 + b * 193, 100)

  defp run_bulk_user_test(lv_pid, total_users) do
    try do
      with :ok <- ensure_pipeline_ready() do
        entities = 5
        report_every = max(1, div(total_users, 20))
        entity_ids = for i <- 1..entities, do: "candidate_#{i}"
        counters = :counters.new(3, [:write_concurrency])
        start_ms = System.monotonic_time(:millisecond)

        send(lv_pid, {:test_output, "Starting #{format_number(total_users)}-user REAL ingest stress test...\n"})
        send(lv_pid, {:test_output, "Path: Velo.ingest_vote -> EventProducer -> Broadway -> PostgreSQL\n"})

        Enum.each(1..total_users, fn i ->
          entity_id = Enum.at(entity_ids, rem(i - 1, entities))
          payload = %{
            user_id: "bulk-user-#{i}",
            entity_id: entity_id,
            timestamp: System.system_time(:millisecond),
            schema_version: 1,
            payload: %{source: "dashboard_bulk_real"}
          }

          case Velo.ingest_vote(payload) do
            {:ok, _} -> :counters.add(counters, 1, 1)
            {:error, :backpressure} -> :counters.add(counters, 2, 1)
            {:error, _} -> :counters.add(counters, 3, 1)
          end

          if rem(i, report_every) == 0 do
            send(lv_pid, {:test_output, "Progress: #{format_number(i)} / #{format_number(total_users)} users\n"})
          end
        end)

        accepted = :counters.get(counters, 1)
        backpressure = :counters.get(counters, 2)
        errors = :counters.get(counters, 3)
        _ = wait_for_db_rows(accepted)

        elapsed_ms = System.monotonic_time(:millisecond) - start_ms
        throughput = if elapsed_ms > 0, do: trunc(accepted / (elapsed_ms / 1_000)), else: 0
        snapshot = Velo.snapshot()

        send(lv_pid, {:test_output, "\n=== Bulk Users Results ===\n"})
        send(lv_pid, {:test_output, "Elapsed: #{elapsed_ms}ms\n"})
        send(lv_pid, {:test_output, "Users simulated: #{format_number(total_users)}\n"})
        send(lv_pid, {:test_output, "Accepted: #{format_number(accepted)}\n"})
        send(lv_pid, {:test_output, "Backpressure: #{format_number(backpressure)}\n"})
        send(lv_pid, {:test_output, "Errors: #{format_number(errors)}\n"})
        send(lv_pid, {:test_output, "Throughput (accepted): #{format_number(throughput)} votes/sec\n"})
        send(lv_pid, {:test_output, "Snapshot votes: #{format_number(snapshot.total_votes)}\n"})
        send(lv_pid, {:test_output, "Snapshot db_rows: #{format_number(snapshot.metrics.db_rows)}\n"})
        send(lv_pid, {:test_output, "Snapshot queue_depth: #{format_number(snapshot.metrics.queue_depth)}\n"})
        send(lv_pid, {:test_output, "Snapshot entities: #{format_number(snapshot.entity_count)}\n"})
        send(lv_pid, {:test_done, 0})
      else
        {:error, reason} ->
          send(lv_pid, {:test_output, "\nBulk test aborted: pipeline not ready (#{inspect(reason)})\n"})
          send(lv_pid, {:test_done, 1})
      end
    rescue
      error ->
        send(lv_pid, {:test_output, "\nBulk test failed: #{Exception.message(error)}\n"})
        send(lv_pid, {:test_done, 1})
    catch
      kind, reason ->
        send(lv_pid, {:test_output, "\nBulk test crashed: #{inspect({kind, reason})}\n"})
        send(lv_pid, {:test_done, 1})
    end
  end

  defp wait_for_db_rows(target_rows) when is_integer(target_rows) and target_rows >= 0 do
    deadline = System.monotonic_time(:millisecond) + 120_000
    do_wait_for_db_rows(target_rows, deadline)
  end

  defp do_wait_for_db_rows(target_rows, deadline) do
    current = SystemMetrics.snapshot().db_rows

    cond do
      current >= target_rows ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        :timeout

      true ->
        Process.sleep(250)
        do_wait_for_db_rows(target_rows, deadline)
    end
  end

  defp format_number(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp format_number(_), do: "0"

  defp default_metrics do
    %{
      live_users: 0,
      total_votes: 0,
      db_rows: 0,
      queue_depth: 0,
      ingest_count: 0,
      backpressure_count: 0,
      flush_failures: 0,
      entities: %{},
      entity_count: 0,
      updated_at: DateTime.utc_now()
    }
  end

  defp default_hardware do
    %{cpu_cores: 8, ram_gb: 16.0, nic_gbps: 1.0, avg_payload_bytes: 350, msg_rate_per_socket: 1.5}
  end

  defp test_scenarios do
    [
      %{
        id: "steady_pipeline",
        label: "Steady Pipeline",
        description: "Realistic steady traffic through full ingest path with balanced entities and no malformed payloads."
      },
      %{
        id: "repeat_voters",
        label: "Repeat Voters",
        description: "Smaller user pool where each user casts many votes, validating repeated-user behavior and persistence stability."
      },
      %{
        id: "hot_entity_skew",
        label: "Hot Entity Skew",
        description: "90% of traffic targets one entity to stress hotspot contention and queue/persistence handling."
      },
      %{
        id: "mixed_bad_payloads",
        label: "Mixed Bad Payloads",
        description: "Injects invalid payloads alongside valid votes to verify validator rejections and pipeline resilience."
      },
      %{
        id: "burst_spikes",
        label: "Burst Spikes",
        description: "Multi-phase spike traffic with cooldowns, skew, and malformed bursts to emulate real incident-style load."
      }
    ]
  end

  defp scenario_label("steady_pipeline"), do: "scenario steady_pipeline --users 1000 --votes-per-user 5 --balanced"
  defp scenario_label("repeat_voters"), do: "scenario repeat_voters --users 400 --votes-per-user 30"
  defp scenario_label("hot_entity_skew"), do: "scenario hot_entity_skew --hot-entity 90% --users 1500"
  defp scenario_label("mixed_bad_payloads"), do: "scenario mixed_bad_payloads --invalid 20%"
  defp scenario_label("burst_spikes"), do: "scenario burst_spikes --multi-phase --skew --invalid-burst"
  defp scenario_label(_), do: "unknown"

  defp reset_runtime_metrics do
    CounterStore.reset()
    SystemMetrics.reset()
  end

  defp ensure_pipeline_ready do
    _ =
      case Process.whereis(Velo.Persistence.EventPipeline) do
        nil -> Supervisor.start_child(Velo.Supervisor, Velo.Persistence.EventPipeline)
        _pid -> :ok
      end

    wait_for_producer(System.monotonic_time(:millisecond) + 10_000)
  end

  defp wait_for_producer(deadline_ms) do
    cond do
      Velo.Persistence.EventProducer.running?() ->
        :ok

      System.monotonic_time(:millisecond) >= deadline_ms ->
        {:error, :event_producer_not_running}

      true ->
        Process.sleep(100)
        wait_for_producer(deadline_ms)
    end
  end

  defp normalize_hardware(params) do
    %{
      cpu_cores: parse_int(params["cpu_cores"], 8),
      ram_gb: parse_float(params["ram_gb"], 16.0),
      nic_gbps: parse_float(params["nic_gbps"], 1.0),
      avg_payload_bytes: parse_int(params["avg_payload_bytes"], 350),
      msg_rate_per_socket: parse_float(params["msg_rate_per_socket"], 1.5)
    }
  end

  defp fetch_db_vote_count do
    case Ecto.Adapters.SQL.query(Repo, "SELECT COUNT(*) FROM pulse_events_log", []) do
      {:ok, %{rows: [[count]]}} when is_integer(count) -> count
      _ -> 0
    end
  end

  defp load_sql_viewer(socket, opts \\ []) do
    tables = fetch_sql_tables()
    chosen_table = Keyword.get(opts, :table, socket.assigns.sql_selected_table)

    selected_table =
      cond do
        is_binary(chosen_table) and chosen_table in tables -> chosen_table
        is_binary(socket.assigns.sql_selected_table) and socket.assigns.sql_selected_table in tables -> socket.assigns.sql_selected_table
        true -> List.first(tables)
      end

    limit = parse_int(socket.assigns.sql_limit, 100) |> min(1_000) |> max(1)

    case selected_table do
      nil ->
        socket
        |> assign(:sql_tables, tables)
        |> assign(:sql_selected_table, nil)
        |> assign(:sql_columns, [])
        |> assign(:sql_rows, [])
        |> assign(:sql_error, nil)

      table ->
        case fetch_table_preview(table, limit) do
          {:ok, columns, rows} ->
            socket
            |> assign(:sql_tables, tables)
            |> assign(:sql_selected_table, table)
            |> assign(:sql_columns, columns)
            |> assign(:sql_rows, rows)
            |> assign(:sql_error, nil)

          {:error, reason} ->
            socket
            |> assign(:sql_tables, tables)
            |> assign(:sql_selected_table, table)
            |> assign(:sql_columns, [])
            |> assign(:sql_rows, [])
            |> assign(:sql_error, "Failed to load SQL data: #{inspect(reason)}")
        end
    end
  end

  defp fetch_sql_tables do
    query = """
    SELECT table_name
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_type = 'BASE TABLE'
    ORDER BY table_name
    """

    case Ecto.Adapters.SQL.query(Repo, query, []) do
      {:ok, %{rows: rows}} -> Enum.map(rows, fn [name] -> name end)
      _ -> []
    end
  end

  defp fetch_table_preview(table_name, limit) do
    query = "SELECT * FROM public.#{quote_identifier(table_name)} LIMIT #{limit}"

    case Ecto.Adapters.SQL.query(Repo, query, []) do
      {:ok, %{columns: columns, rows: rows}} ->
        safe_rows =
          Enum.map(rows, fn row ->
            Enum.map(row, &sanitize_sql_cell/1)
          end)

        {:ok, columns, safe_rows}

      {:error, reason} -> {:error, reason}
    end
  end

  defp run_read_only_query(""), do: {:error, "Query is empty."}

  defp run_read_only_query(raw_query) do
    normalized =
      raw_query
      |> String.trim()
      |> String.trim_trailing(";")

    cond do
      normalized == "" ->
        {:error, "Query is empty."}

      String.contains?(normalized, ";") ->
        {:error, "Only one statement is allowed."}

      not read_only_query?(normalized) ->
        {:error, "Only read-only SELECT/WITH queries are allowed."}

      true ->
        case Ecto.Adapters.SQL.query(Repo, normalized, []) do
          {:ok, %{columns: columns, rows: rows}} ->
            safe_rows = Enum.map(rows, fn row -> Enum.map(row, &sanitize_sql_cell/1) end)
            {:ok, columns, safe_rows}

          {:ok, _result} ->
            {:ok, [], []}

          {:error, reason} ->
            {:error, "SQL error: #{inspect(reason)}"}
        end
    end
  end

  defp read_only_query?(query) when is_binary(query) do
    q = String.downcase(String.trim_leading(query))
    String.starts_with?(q, "select") or String.starts_with?(q, "with")
  end

  defp quote_identifier(identifier) when is_binary(identifier) do
    "\"" <> String.replace(identifier, "\"", "\"\"") <> "\""
  end

  defp sql_count_hint(nil), do: "SELECT COUNT(*) AS row_count FROM pulse_events_log"
  defp sql_count_hint(table_name) when is_binary(table_name), do: "SELECT COUNT(*) AS row_count FROM #{table_name}"

  defp format_sql_value(nil), do: "NULL"
  defp format_sql_value(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp format_sql_value(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp format_sql_value(%Date{} = date), do: Date.to_iso8601(date)
  defp format_sql_value(%Time{} = time), do: Time.to_iso8601(time)

  defp format_sql_value(value) when is_map(value) or is_list(value) do
    case Jason.encode(value) do
      {:ok, json} -> json
      _ -> inspect(value)
    end
  end

  defp format_sql_value(value), do: inspect(value)

  defp sanitize_sql_cell(nil), do: nil

  defp sanitize_sql_cell(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp sanitize_sql_cell(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp sanitize_sql_cell(%Date{} = date), do: Date.to_iso8601(date)
  defp sanitize_sql_cell(%Time{} = time), do: Time.to_iso8601(time)

  defp sanitize_sql_cell(value) when is_binary(value) do
    cond do
      String.valid?(value) ->
        value

      match?({:ok, _}, Ecto.UUID.load(value)) ->
        {:ok, uuid} = Ecto.UUID.load(value)
        uuid

      true ->
        "0x" <> Base.encode16(value, case: :lower)
    end
  end

  defp sanitize_sql_cell(value) when is_map(value) or is_list(value) do
    case Jason.encode(value) do
      {:ok, json} -> json
      _ -> inspect(value)
    end
  end

  defp sanitize_sql_cell(value), do: inspect(value)

  defp parse_int(nil, default), do: default
  defp parse_int(value, _default) when is_integer(value), do: value
  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> default
    end
  end

  defp parse_float(nil, default), do: default
  defp parse_float(value, _default) when is_float(value), do: value
  defp parse_float(value, default) when is_binary(value) do
    case Float.parse(value) do
      {float, _} -> float
      _ -> default
    end
  end
end
