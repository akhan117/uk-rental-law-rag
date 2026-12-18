"""Snapshot date from the legislation actually shipped with this build."""
import json
import os
from datetime import date
from functools import cache
from pathlib import Path

LEGAL_NOTICE = "Legal information, not legal advice."


@cache
def law_as_of() -> date | None:
    root = Path(os.environ.get("RAG_DATA_DIR") or Path(__file__).resolve().parents[1] / "data")
    path = root / "processed" / "legislation_chunks.jsonl"
    if not path.is_file():
        return None
    with path.open(encoding="utf-8") as source:
        dates = {json.loads(line).get("retrieval_date") for line in source if line.strip()}
    # The oldest recorded date is the freshness floor for a mixed snapshot.
    try:
        return min((date.fromisoformat(value) for value in dates), default=None)
    except (TypeError, ValueError):
        return None
