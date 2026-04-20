# Velo

Velo is a real-time event simulation engine for high-concurrency voting workloads,
built with Elixir, Phoenix LiveView, Broadway, and TimescaleDB.

It is designed to feel operationally real: high write throughput, queue backpressure,
validation failures, persistence batching, and live observability in one dashboard.

## Why Velo

- Lock-free vote counters with ETS atomic updates
- Lock-free runtime metrics using OTP counters
- Broadway pipeline for buffered batch persistence
- TimescaleDB-backed event log with live row visibility
- LiveView dashboard for stress scenarios, SQL inspection, and capacity planning

## Prerequisites

- Elixir 1.19+
- Erlang/OTP 27+
- PostgreSQL/TimescaleDB (or Docker Compose)

## Quick Start (Local)

```bash
docker compose up -d db
mix deps.get
mix ecto.create
mix ecto.migrate
mix phx.server
```

Open http://localhost:4000/dashboard.

## Quick Start (Docker App + DB)

```bash
docker compose up --build
```

## Key Endpoints

| Route | Description |
|---|---|
| GET /health | Liveness probe |
| GET /ready | Readiness probe (DB + pipeline health) |
| GET /dashboard | Live operations dashboard |
| ws://localhost:4000/socket | WebSocket vote submission |
# Velo

Velo is a high-concurrency, real-time voting simulation platform built with Elixir, Phoenix LiveView, Broadway, and TimescaleDB.

It is optimized for realistic ingestion testing under pressure, with live operational visibility and persistence verification.

## Why Velo

- Lock-free in-memory vote aggregation with ETS counters.
- Lock-free runtime metrics with OTP `:counters`.
- Broadway-based async persistence pipeline to PostgreSQL/TimescaleDB.
- Live dashboard for throughput, queue depth, backpressure, flush failures, and DB row tracking.
- Built-in realistic stress scenarios, not only synthetic happy-path tests.

## Core Stack

- Elixir 1.19+
- Erlang/OTP 27+
- Phoenix + LiveView + Channels
- Broadway + GenStage
- PostgreSQL / TimescaleDB
- Bandit HTTP server

## Quick Start

### Docker-first

```bash
docker compose up -d
docker compose exec -T velo mix ecto.create
docker compose exec -T velo mix ecto.migrate
docker compose exec -T velo mix test
```

Open:

- Dashboard: `http://localhost:4000/dashboard`
- Health: `http://localhost:4000/health`
- Ready: `http://localhost:4000/ready`

### Local mix flow

```bash
mix deps.get
mix ecto.create
mix ecto.migrate
mix test
mix phx.server
```

## Dashboard Features

### Live Metrics

- Live users
- Total votes
- DB rows
- Queue depth
- Ingested events
- Backpressure
- Flush failures
- Entity count

### SQL Viewer

- Open/hide SQL viewer panel
- Browse public tables and preview rows/columns
- Custom SQL input with read-only execution (`SELECT` / `WITH`)
- Safe single-statement guard
- Query hint supports row-count pattern, for example:
  `SELECT COUNT(*) AS row_count FROM pulse_events_log`

### Capacity Estimator

Inputs:

- CPU cores
- RAM (GB)
- NIC (Gbps)
- Avg payload bytes
- Msg/sec per socket

Outputs:

- Recommended socket capacity
- Conservative target
- Aggressive target
- Limiting factor (cpu/memory/network)

## Realistic Test Runner Scenarios

The dashboard now focuses on real-world failure/pressure shapes:

- Steady Pipeline
  Balanced steady load through full ingestion and persistence path.

- Repeat Voters
  Smaller user pool with many repeated votes per user.

- Hot Entity Skew
  Majority of traffic targets one entity to test hot-key pressure.

- Mixed Bad Payloads
  Mixes valid and malformed events to stress validation and resilience.

- Burst Spikes
  Multi-phase burst traffic with skew and invalid payload bursts.

- Custom Users
  Manual stress run where you choose user count (default 1000).

## Fast Persistence Smoke Test

For quick verification that accepted votes are persisted:

```bash
docker compose exec -T velo sh -lc 'PORT=4010 mix run test/quick_1000_users_test.exs --users 1000 --entities 5 --timeout 20000'
```

Expected outcome:

- Accepted > 0
- Final DB rows increases accordingly
- Result should print `PASS`

## Endpoints

| Route | Description |
|---|---|
| `GET /health` | Liveness probe |
| `GET /ready` | Readiness probe (DB + pipeline health) |
| `GET /dashboard` | Live operations dashboard |
| `ws://localhost:4000/socket` | Vote submission socket |

## Data Path

```text
Client -> VoteChannel.submit_vote
       -> Validator.normalize
       -> CounterStore (ETS)
       -> EventProducer (GenStage buffer)
       -> Broadway processors/batcher
       -> Repo.insert_all -> pulse_events_log
       -> StatePublisher snapshot broadcast -> Dashboard
```

## Notes

- DB row count in dashboard reflects successful inserts, not only accepted attempts.
- SQL Viewer intentionally blocks write statements for safety.
