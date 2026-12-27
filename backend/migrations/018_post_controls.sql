ALTER TABLE posts
  ADD COLUMN IF NOT EXISTS comments_disabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS hide_like_count BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS sharing_disabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS visibility TEXT NOT NULL DEFAULT 'default'
    CHECK (visibility IN ('default', 'followers', 'only_me')),
  ADD COLUMN IF NOT EXISTS location TEXT NOT NULL DEFAULT '';
