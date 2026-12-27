CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX IF NOT EXISTS profiles_username_trgm_idx
  ON profiles USING gin ((lower(username::text)) gin_trgm_ops);

CREATE INDEX IF NOT EXISTS profiles_display_name_trgm_idx
  ON profiles USING gin ((lower(display_name)) gin_trgm_ops);
