CREATE INDEX IF NOT EXISTS posts_public_activity_idx
  ON posts (user_id, published_at DESC) WHERE visibility = 'default';
