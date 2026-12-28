-- Receipts survive deletion of individual items so a delayed retry cannot
-- recreate removed content. No message bodies or media are stored here.
CREATE TABLE delivery_receipts (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  destination text NOT NULL,
  resource_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, request_id)
);
CREATE INDEX delivery_receipts_created_idx ON delivery_receipts(created_at);
