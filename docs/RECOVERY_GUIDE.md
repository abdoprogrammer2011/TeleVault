# TeleVault Recovery Guide

Recovery requires the Recovery Key and Telegram chat export/messages. PostgreSQL is not required.

1. Preserve Telegram chat export/media and encrypted snapshot messages.
2. Locate and assemble the versioned recovery snapshot chunks.
3. Derive the recovery KEK using snapshot KDF parameters and the Recovery Key.
4. Unwrap MK.
5. Unwrap each version File Key.
6. Download/assemble file chunks and verify headers, AAD, GCM authentication, ciphertext hashes, and final SHA-256.
7. Restore to a local file and verify independently.

Telegram bots cannot delete messages older than 48 hours. Orphaned encrypted blobs may remain after server purge.

## Database backup and restore

- Schedule PostgreSQL `pg_dump --format=custom --compress=9 --file=/backup/televault.dump televault` from a trusted operator host/sidecar.
- Encrypt and restrict backup storage; database backups contain account/verifier and ciphertext metadata, not plaintext file content or MK/File Keys if cryptographic boundaries hold.
- Test restore into a non-production PostgreSQL instance, run migrations if needed, and verify application health and sample encrypted data.
- For disaster restore of files, Telegram export/chat plus Recovery Key is the documented independent flow.
