"""Optional pgvector storage for the dense half of hybrid retrieval."""
from pathlib import Path


def connect(dsn):
    try:
        import psycopg
    except ImportError as exc:
        raise RuntimeError("Install requirements-pgvector.txt to use RAG_PGVECTOR_DSN.") from exc
    return psycopg.connect(dsn, connect_timeout=5)


def vector_literal(embedding):
    return "[" + ",".join(str(float(value)) for value in embedding) + "]"


class PgVectorCollection:
    def __init__(self, dsn):
        self.dsn = dsn

    def query(self, *, query_embeddings, n_results, where=None):
        from psycopg.types.json import Jsonb

        with connect(self.dsn) as conn:
            rows = conn.execute(
                """
                SELECT chunk_id, embedding <=> %s::vector AS distance
                FROM raglaw_chunks WHERE metadata @> %s
                ORDER BY distance, chunk_id LIMIT %s
                """,
                (vector_literal(query_embeddings[0]), Jsonb(where or {}), n_results),
            ).fetchall()
        return {"ids": [[row[0] for row in rows]], "distances": [[row[1] for row in rows]]}

    def get(self, *, ids, include):
        with connect(self.dsn) as conn:
            rows = conn.execute(
                "SELECT chunk_id, document, metadata FROM raglaw_chunks WHERE chunk_id = ANY(%s)",
                (ids,),
            ).fetchall()
        return {key: [row[i] for row in rows] for i, key in
                enumerate(("ids", "documents", "metadatas"))}


def migrate(conn):
    path = Path(__file__).resolve().parents[1] / "migrations" / "001_pgvector.sql"
    conn.execute(path.read_text(encoding="utf-8"))
