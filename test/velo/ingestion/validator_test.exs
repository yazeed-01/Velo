defmodule Velo.Ingestion.ValidatorTest do
  use ExUnit.Case, async: true

  alias Velo.Ingestion.Validator

  test "normalizes valid payload" do
    payload = %{
      "user_id" => "u-1",
      "entity_id" => "candidate_a",
      "timestamp" => "2026-04-18T12:00:00Z",
      "schema_version" => 1
    }

    assert {:ok, event} = Validator.normalize(payload)
    assert event.user_id == "u-1"
    assert event.entity_id == "candidate_a"
    assert {:ok, _} = Ecto.UUID.cast(event.event_id)
  end

  test "keeps valid client-supplied event_id" do
    payload = %{
      "event_id" => Ecto.UUID.generate(),
      "user_id" => "u-1",
      "entity_id" => "candidate_a",
      "timestamp" => "2026-04-18T12:00:00Z",
      "schema_version" => 1
    }

    assert {:ok, event} = Validator.normalize(payload)
    assert event.event_id == payload["event_id"]
  end

  test "rejects invalid client-supplied event_id" do
    payload = %{
      "event_id" => "not-a-uuid",
      "user_id" => "u-1",
      "entity_id" => "candidate_a",
      "timestamp" => "2026-04-18T12:00:00Z",
      "schema_version" => 1
    }

    assert {:error, {:invalid_field, :event_id}} = Validator.normalize(payload)
  end

  test "rejects invalid payload" do
    assert {:error, _reason} = Validator.normalize(%{"foo" => "bar"})
  end
end
