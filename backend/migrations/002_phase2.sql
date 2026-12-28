CREATE TABLE folders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parent_folder_id uuid REFERENCES folders(id) ON DELETE SET NULL,
  encrypted_metadata bytea NOT NULL,
  trash_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE files
  ADD COLUMN IF NOT EXISTS folder_id uuid REFERENCES folders(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS current_version_id uuid REFERENCES file_versions(id),
  ADD COLUMN IF NOT EXISTS trash_at timestamptz,
  ADD COLUMN IF NOT EXISTS purge_due_at timestamptz;

CREATE TABLE file_dedup (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  hmac_sha256 bytea NOT NULL,
  file_version_id uuid REFERENCES file_versions(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(user_id, hmac_sha256)
);

CREATE INDEX idx_folders_user ON folders(user_id);
CREATE INDEX idx_files_folder ON files(folder_id);
CREATE INDEX idx_files_trash ON files(trash_at, purge_due_at);
CREATE INDEX idx_file_dedup_user ON file_dedup(user_id, hmac_sha256);
