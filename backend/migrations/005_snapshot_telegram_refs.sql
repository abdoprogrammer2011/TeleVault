ALTER TABLE encrypted_index_snapshots
  ADD COLUMN IF NOT EXISTS ciphertext_sha256 bytea,
  ADD COLUMN IF NOT EXISTS ciphertext_size bigint;

ALTER TABLE encrypted_index_snapshots
  DROP COLUMN IF EXISTS ciphertext;

COMMENT ON TABLE encrypted_index_snapshots IS
  'Encrypted index snapshot metadata and Telegram pointers. Ciphertext is stored in Telegram, not PostgreSQL.';
