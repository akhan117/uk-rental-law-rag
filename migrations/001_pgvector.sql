CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS raglaw_source_versions (
    chunk_id text NOT NULL,
    version text NOT NULL,
    source_url text,
    source_retrieved_on date,
    effective_on date,
    imported_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (chunk_id, version)
);

CREATE TABLE IF NOT EXISTS raglaw_chunks (
    chunk_id text PRIMARY KEY,
    version text NOT NULL,
    document text NOT NULL,
    metadata jsonb NOT NULL,
    embedding vector(384) NOT NULL,
    FOREIGN KEY (chunk_id, version) REFERENCES raglaw_source_versions(chunk_id, version)
);
