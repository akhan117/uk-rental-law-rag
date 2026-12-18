import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ingestion"))

from refresh_pgvector import changes


def test_refresh_plan_only_imports_changed_rows_and_is_idempotent():
    initial = [{"chunk_id": "same", "text": "A"}, {"chunk_id": "change", "text": "B"},
               {"chunk_id": "delete", "text": "C"}]
    first, removed = changes({}, initial)
    assert set(first) == {"same", "change", "delete"}
    assert not removed
    previous = {key: version for key, (version, _) in first.items()}
    assert changes(previous, initial) == ({}, [])

    updated = [initial[0], {"chunk_id": "change", "text": "new"}, {"chunk_id": "add", "text": "D"}]
    delta, removed = changes(previous, updated)
    assert set(delta) == {"change", "add"}
    assert removed == ["delete"]
    next_versions = {"same": previous["same"], **{key: value[0] for key, value in delta.items()}}
    assert changes(next_versions, updated) == ({}, [])
