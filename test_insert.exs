rows = [
  %{
    event_id: Ecto.UUID.generate(),
    user_id: "test_user",
    entity_id: "candidate_1",
    payload: %{source: "test_script"},
    inserted_at: DateTime.utc_now()
  }
]

res = Velo.Repo.insert_all(Velo.Persistence.PulseEvent, rows, on_conflict: :nothing)
IO.inspect(res, label: "INSERT RESULT")
