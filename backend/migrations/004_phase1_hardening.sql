CREATE TABLE IF NOT EXISTS totp_backup_codes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  code_hash bytea NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(user_id, code_hash)
);

CREATE INDEX IF NOT EXISTS idx_totp_backup_unused ON totp_backup_codes(user_id, used_at);

CREATE TABLE IF NOT EXISTS encrypted_index_snapshots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('manual','periodic','recovery')),
  sequence bigint NOT NULL,
  ciphertext bytea NOT NULL,
  chunk_count integer NOT NULL,
  pinned boolean NOT NULL DEFAULT false,
  telegram_message_id bigint,
  telegram_file_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(user_id, sequence)
);

CREATE TABLE IF NOT EXISTS encrypted_index_snapshot_chunks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  snapshot_id uuid NOT NULL REFERENCES encrypted_index_snapshots(id) ON DELETE CASCADE,
  chunk_index bigint NOT NULL,
  ciphertext_sha256 bytea NOT NULL,
  ciphertext_size bigint NOT NULL,
  telegram_message_id bigint,
  telegram_file_id text,
  UNIQUE(snapshot_id, chunk_index)
);
