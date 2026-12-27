ALTER TABLE posts
  ADD COLUMN IF NOT EXISTS aspect_mode TEXT NOT NULL DEFAULT 'original'
    CHECK (aspect_mode IN ('original', '1:1', '4:5', '16:9')),
  ADD COLUMN IF NOT EXISTS published_at TIMESTAMPTZ NOT NULL DEFAULT now();

ALTER TABLE post_media
  ADD COLUMN IF NOT EXISTS alt_text TEXT NOT NULL DEFAULT '';
