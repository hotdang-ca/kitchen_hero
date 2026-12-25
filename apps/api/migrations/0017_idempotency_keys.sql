CREATE TABLE idempotency_keys (
    idempotency_key TEXT NOT NULL,
    principal_scope TEXT NOT NULL,
    method TEXT NOT NULL,
    path TEXT NOT NULL,
    request_hash TEXT NOT NULL,
    status_code INTEGER NOT NULL,
    response_body TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (idempotency_key, principal_scope, method, path)
);

CREATE INDEX idx_idempotency_keys_expires_at
    ON idempotency_keys (expires_at);
