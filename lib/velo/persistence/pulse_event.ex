defmodule Velo.Persistence.PulseEvent do
  @moduledoc """
  Minimal Ecto schema for `pulse_events_log`.

  Used exclusively with `Repo.insert_all/3` so that Ecto has the column type
  information it needs to correctly cast:
    - `event_id`   — Ecto.UUID  → PostgreSQL UUID
    - `payload`    — :map       → PostgreSQL JSONB
    - `inserted_at`— utc_datetime_usec → TIMESTAMPTZ

  Without a schema, `insert_all` with a raw table-name string bypasses all
  type inference and Postgrex cannot determine the wire format for complex
  types, causing silent encode errors for JSONB/UUID columns.
  """

  use Ecto.Schema

  @primary_key false
  schema "pulse_events_log" do
    field :event_id, Ecto.UUID
    field :user_id, :string
    field :entity_id, :string
    field :payload, :map
    field :inserted_at, :utc_datetime_usec
  end
end
