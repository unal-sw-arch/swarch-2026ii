CREATE TABLE public.dpop_replays (
    jkt TEXT NOT NULL,
    jti TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (jkt, jti)
);

CREATE INDEX dpop_replays_expires_at_idx ON public.dpop_replays (expires_at);
