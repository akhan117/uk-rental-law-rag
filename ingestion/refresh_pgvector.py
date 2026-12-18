"""Import a reviewed processed snapshot into pgvector. Safe to schedule repeatedly."""
import hashlib
import json
import os

from build_index import EMBED_MODEL, SentenceTransformer, load_chunks
from chunk_quality import has_operative_text
from pgvector_store import connect, migrate, vector_literal


def changes(previous, snapshot):
    changed = {}
    for chunk in snapshot:
        payload = json.dumps(chunk, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        version = hashlib.sha256(f"{EMBED_MODEL}\n{payload}".encode()).hexdigest()
        if previous.get(chunk["chunk_id"]) != version:
            changed[chunk["chunk_id"]] = (version, chunk)
    return changed, sorted(previous.keys() - {c["chunk_id"] for c in snapshot})


def refresh(conn, snapshot):
    from psycopg.types.json import Jsonb

    # Serialize overlapping scheduled refreshes and publish the snapshot atomically.
    conn.execute("SELECT pg_advisory_xact_lock(782139506)")
    migrate(conn)
    previous = dict(conn.execute("SELECT chunk_id, version FROM raglaw_chunks").fetchall())
    changed, removed = changes(previous, snapshot)
    if changed:
        items = list(changed.items())
        model = SentenceTransformer(EMBED_MODEL)
        vectors = model.encode([record["text"] for _, (_, record) in items],
                               normalize_embeddings=True, show_progress_bar=False)
        for (chunk_id, (version, record)), embedding in zip(items, vectors, strict=True):
            meta = {k: v for k, v in record.items() if k not in ("text", "chunk_id") and v is not None}
            conn.execute(
                """
                INSERT INTO raglaw_source_versions
                    (chunk_id, version, source_url, source_retrieved_on, effective_on)
                VALUES (%s, %s, %s, %s, %s) ON CONFLICT DO NOTHING
                """,
                (chunk_id, version, meta.get("url"), meta.get("retrieval_date"), meta.get("effective_date")),
            )
            conn.execute(
                """
                INSERT INTO raglaw_chunks (chunk_id, version, document, metadata, embedding)
                VALUES (%s, %s, %s, %s, %s::vector)
                ON CONFLICT (chunk_id) DO UPDATE SET version = EXCLUDED.version,
                    document = EXCLUDED.document, metadata = EXCLUDED.metadata, embedding = EXCLUDED.embedding
                """,
                (chunk_id, version, record["text"], Jsonb(meta), vector_literal(embedding)),
            )
    if removed:
        conn.execute("DELETE FROM raglaw_chunks WHERE chunk_id = ANY(%s)", (removed,))
    return len(changed), len(removed)


def main():
    snapshot = [chunk for chunk in load_chunks() if has_operative_text(chunk["text"])]
    ids = {chunk["chunk_id"] for chunk in snapshot}
    if not snapshot or len(ids) != len(snapshot):
        raise SystemExit("Refresh requires a non-empty processed snapshot with unique chunk IDs.")
    with connect(os.environ["RAG_PGVECTOR_DSN"]) as conn:
        updated, removed = refresh(conn, snapshot)
    print(f"{len(snapshot)} active chunks, {updated} imported or changed, {removed} removed")


if __name__ == "__main__":
    main()
