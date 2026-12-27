-- Support the API's periodic auth cleanup (auth.Service.PruneExpired) without
-- full-table scans when deleting stale rate-limit buckets and expired sessions,
-- access tokens, and challenges.
CREATE INDEX IF NOT EXISTS auth_rate_limits_window_idx ON auth_rate_limits(window_started_at);
CREATE INDEX IF NOT EXISTS auth_sessions_expires_idx ON auth_sessions(expires_at);
CREATE INDEX IF NOT EXISTS auth_access_tokens_expires_idx ON auth_access_tokens(expires_at);
CREATE INDEX IF NOT EXISTS auth_challenges_expires_idx ON auth_challenges(expires_at);
