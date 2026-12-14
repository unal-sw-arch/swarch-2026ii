-- Sessions authorized by login. The migration runner owns the transaction.
CREATE TABLE public.sessions (
    sid TEXT PRIMARY KEY CHECK (length(sid) = 43),
    user_id INTEGER NOT NULL REFERENCES public.users(id),
    client TEXT NOT NULL CHECK (client IN ('admin', 'operational')),
    jkt TEXT NOT NULL CHECK (length(jkt) = 43),
    issued_at TIMESTAMPTZ NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ NULL,
    CHECK (expires_at > issued_at),
    CHECK (revoked_at IS NULL OR revoked_at >= issued_at)
);

CREATE INDEX sessions_user_id_idx ON public.sessions (user_id);
CREATE INDEX sessions_expires_at_idx ON public.sessions (expires_at);
