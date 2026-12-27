ALTER TABLE comments
  ADD COLUMN IF NOT EXISTS parent_id UUID REFERENCES comments(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS comments_parent_idx ON comments(parent_id) WHERE parent_id IS NOT NULL;

ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_message_type_check;
ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_body_len_v2;

ALTER TABLE messages
  ADD CONSTRAINT messages_message_type_check
    CHECK (message_type IN ('text', 'image', 'video', 'audio', 'post_share'));

ALTER TABLE messages
  ADD CONSTRAINT messages_body_len_v2 CHECK (
    (deleted_at IS NOT NULL AND body = '')
    OR (message_type IN ('image', 'video', 'audio', 'post_share') AND char_length(body) <= 2000)
    OR (message_type = 'text' AND char_length(body) BETWEEN 1 AND 2000)
  );

ALTER TABLE profiles
  ADD COLUMN IF NOT EXISTS notify_likes BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS notify_comments BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS notify_follows BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS notify_dms BOOLEAN NOT NULL DEFAULT true;
