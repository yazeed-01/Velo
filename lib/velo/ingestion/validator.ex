defmodule Velo.Ingestion.Validator do
  @moduledoc """
  Validates and normalizes incoming vote payloads.
  """

  @required_fields ~w(user_id entity_id timestamp schema_version)a

  @spec normalize(map()) :: {:ok, map()} | {:error, term()}
  def normalize(payload) when is_map(payload) do
    case missing_fields(payload) do
      [] -> build_event(payload)
      missing -> {:error, {:missing_fields, missing}}
    end
  end

  def normalize(_), do: {:error, :invalid_payload}

  defp missing_fields(payload) do
    Enum.filter(@required_fields, fn field ->
      Map.get(payload, field) in [nil, ""] and Map.get(payload, Atom.to_string(field)) in [nil, ""]
    end)
  end

  defp build_event(payload) do
    with {:ok, user_id} <- get_string(payload, :user_id),
         {:ok, entity_id} <- get_string(payload, :entity_id),
         {:ok, timestamp} <- get_timestamp(payload),
         {:ok, schema_version} <- get_integer(payload, :schema_version),
         {:ok, event_id} <- get_uuid(payload) do
      {:ok,
       %{
         event_id: event_id,
         user_id: user_id,
         entity_id: entity_id,
         timestamp: timestamp,
         schema_version: schema_version,
         payload: Map.get(payload, :payload, Map.get(payload, "payload", %{}))
       }}
    end
  end

  defp get_string(payload, key) do
    value = Map.get(payload, key, Map.get(payload, Atom.to_string(key)))

    if is_binary(value) and String.trim(value) != "" do
      {:ok, value}
    else
      {:error, {:invalid_field, key}}
    end
  end

  defp get_integer(payload, key) do
    value = Map.get(payload, key, Map.get(payload, Atom.to_string(key)))

    cond do
      is_integer(value) -> {:ok, value}
      is_binary(value) ->
        case Integer.parse(value) do
          {int, ""} -> {:ok, int}
          _ -> {:error, {:invalid_field, key}}
        end

      true ->
        {:error, {:invalid_field, key}}
    end
  end

  defp get_timestamp(payload) do
    value = Map.get(payload, :timestamp, Map.get(payload, "timestamp"))

    cond do
      is_integer(value) -> {:ok, DateTime.from_unix!(value, :millisecond)}
      is_binary(value) -> DateTime.from_iso8601(value) |> normalize_datetime_result()
      true -> {:error, {:invalid_field, :timestamp}}
    end
  end

  defp normalize_datetime_result({:ok, datetime, _offset}), do: {:ok, datetime}
  defp normalize_datetime_result(_), do: {:error, {:invalid_field, :timestamp}}

  defp get_uuid(payload) do
    value = Map.get(payload, :event_id, Map.get(payload, "event_id", Ecto.UUID.generate()))

    case Ecto.UUID.cast(value) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, {:invalid_field, :event_id}}
    end
  end
end
