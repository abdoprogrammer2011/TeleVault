CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS citext;

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  login_email citext UNIQUE NOT NULL,
  login_password_verifier bytea NOT NULL,
  login_password_salt bytea NOT NULL,
  login_password_kdf_params jsonb NOT NULL,
  totp_secret_ciphertext bytea,
  totp_enabled boolean NOT NULL DEFAULT false,
  mk_password_wrap bytea NOT NULL,
  mk_password_wrap_salt bytea NOT NULL,
  mk_password_wrap_kdf_params jsonb NOT NULL,
  mk_recovery_wrap bytea NOT NULL,
  mk_recovery_wrap_salt bytea NOT NULL,
  mk_recovery_wrap_kdf_params jsonb NOT NULL,
  recovery_key_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE refresh_token_families (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE refresh_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES refresh_token_families(id) ON DELETE CASCADE,
  token_hash bytea NOT NULL UNIQUE,
  replaced_by uuid REFERENCES refresh_tokens(id),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE telegram_link_codes (
  code_hash bytea PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE telegram_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
  chat_id bigint UNIQUE,
  state text NOT NULL CHECK (state IN ('pending','linked','revoked')),
  linked_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE files (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  random_file_id bytea NOT NULL,
  encrypted_metadata bytea NOT NULL,
  trash_at timestamptz,
  purge_due_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(user_id, random_file_id)
);

CREATE TABLE file_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  file_id uuid NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  random_version_id bytea NOT NULL,
  version_number bigint NOT NULL,
  chunk_size bigint NOT NULL,
  wire_budget bigint NOT NULL,
  header_format text NOT NULL,
  algorithm text NOT NULL,
  wrapped_file_key bytea NOT NULL,
  encrypted_metadata bytea NOT NULL,
  ciphertext_hash bytea,
  state text NOT NULL CHECK (state IN ('uploading','ready','failed','purged')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(file_id, random_version_id),
  UNIQUE(file_id, version_number)
);

CREATE TABLE chunks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  file_version_id uuid NOT NULL REFERENCES file_versions(id) ON DELETE CASCADE,
  chunk_index bigint NOT NULL,
  random_chunk_id bytea NOT NULL,
  is_last_chunk boolean NOT NULL,
  ciphertext_hash bytea NOT NULL,
  ciphertext_size bigint NOT NULL,
  telegram_file_id text,
  telegram_message_id bigint,
  upload_state text NOT NULL CHECK (upload_state IN ('pending','uploaded','confirmed','failed')),
  confirmed_at timestamptz,
  UNIQUE(file_version_id, chunk_index),
  UNIQUE(file_version_id, random_chunk_id)
);

CREATE TABLE chunk_operations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  file_version_id uuid NOT NULL REFERENCES file_versions(id) ON DELETE CASCADE,
  chunk_index bigint NOT NULL,
  idempotency_key uuid NOT NULL,
  random_chunk_id bytea NOT NULL,
  ciphertext_hash bytea NOT NULL,
  ciphertext_size bigint NOT NULL,
  chunk_id uuid REFERENCES chunks(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(file_version_id, chunk_index, idempotency_key)
);

CREATE TABLE audit_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid,
  event_type text NOT NULL,
  subject_type text,
  subject_id uuid,
  ip_hash bytea,
  success boolean NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_chunks_version_index ON chunks(file_version_id, chunk_index);
CREATE INDEX idx_files_user_created ON files(user_id, created_at DESC);
CREATE INDEX idx_audit_user_created ON audit_events(user_id, created_at DESC);
