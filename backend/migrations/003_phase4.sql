CREATE TABLE shares (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  file_id uuid NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  version_id uuid NOT NULL REFERENCES file_versions(id) ON DELETE CASCADE,
  public_id text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at > created_at)
);

ALTER TABLE file_versions
  ADD CONSTRAINT uq_file_versions_file_id_id UNIQUE (file_id, id);

ALTER TABLE shares
  ADD CONSTRAINT fk_shares_file_version
  FOREIGN KEY (file_id, version_id)
  REFERENCES file_versions(file_id, id);

CREATE INDEX idx_shares_public ON shares(public_id) WHERE revoked_at IS NULL;
CREATE INDEX idx_shares_owner ON shares(user_id, created_at DESC);
