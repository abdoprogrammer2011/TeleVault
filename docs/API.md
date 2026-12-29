# TeleVault REST API (Phase 1-4, reconciled)

Base URL: `/api/v1`. JSON endpoints require `Authorization: Bearer <access-token>` unless marked public. Binary chunk upload is `application/octet-stream`.

## Conventions

- All authenticated routes use the Fastify JWT access token.
- Refresh session cookie is `refresh_token`, `HttpOnly`, `Secure` in production, `SameSite=Strict`.
- Telegram bot token and webhook secret are backend-only.
- The server must not receive plaintext filenames, MIME types, Encryption Password, MK, File Keys, recovery key, or share File Key.
- Share File Keys are carried only in the URL fragment `#key=...` and must never be sent in HTTP requests or logged.
- Errors: `{"error":{"code":"...", "message":"..."}}`.

## Auth

| Method | Route | Auth | Purpose |
|---|---|---|---|
| POST | `/api/v1/auth/register` | No | Register login verifier and MK wraps |
| POST | `/api/v1/auth/login` | No | Login; optional TOTP |
| POST | `/api/v1/auth/refresh` | Refresh cookie | Rotate refresh token and issue access |
| POST | `/api/v1/auth/logout` | No | Revoke supplied refresh token |
| POST | `/api/v1/auth/sessions/revoke` | Yes | Revoke user's refresh families |
| POST | `/api/v1/auth/encryption-password/change` | Yes | Replace password wrap without reupload |
| POST | `/api/v1/auth/totp/setup` | Yes | Create TOTP secret |
| POST | `/api/v1/auth/totp/enable` | Yes | Enable after code verification |

Register request:

```json
{
  "login_email":"user@example.com",
  "login_password":"login-password",
  "mk_password_wrap":"base64",
  "mk_password_wrap_salt":"base64",
  "mk_password_wrap_kdf_params":{"format":1,"memory":19456,"time":2,"parallelism":1},
  "mk_recovery_wrap":"base64",
  "mk_recovery_wrap_salt":"base64",
  "mk_recovery_wrap_kdf_params":{"format":1,"memory":19456,"time":2,"parallelism":1},
  "recovery_key_id":"opaque-id"
}
```

Login request:

```json
{"login_email":"user@example.com","login_password":"login-password","totp":"123456"}
```

Successful login/refresh response:

```json
{"access_token":"jwt","expires_in":900,"key_record":{"mk_password_wrap":"base64","mk_password_wrap_salt":"base64","mk_password_wrap_kdf_params":{},"mk_recovery_wrap":"base64","mk_recovery_wrap_salt":"base64","mk_recovery_wrap_kdf_params":{},"recovery_key_id":"opaque-id"}}
```

## Telegram

| Method | Route | Auth | Purpose |
|---|---|---|---|
| POST | `/api/v1/telegram/link/start` | Yes | Create expiring deep-link code |
| GET | `/api/v1/telegram/link/status` | Yes | Return link state/chat/date |
| DELETE | `/api/v1/telegram/link` | Yes | Unlink/revoke Telegram association |
| POST | `/api/v1/telegram/webhook` | Telegram secret header | `/start`, `/status`, `/last` |

Webhook must match `X-Telegram-Bot-Api-Secret-Token`. `/status` and `/last` responses contain counts/timestamps only. `/start <code>` stores `chat_id` after code validation.

## Files, versions, chunks

| Method | Route | Auth | Purpose |
|---|---|---|---|
| GET | `/api/v1/files?trash=true|false` | Yes | List owned files |
| POST | `/api/v1/files` | Yes | Create opaque file metadata record |
| PATCH | `/api/v1/files/:fileId/folder` | Yes | Assign/remove folder |
| POST | `/api/v1/files/:fileId/versions` | Yes | Create version |
| GET | `/api/v1/files/:fileId/versions` | Yes | List versions |
| POST | `/api/v1/files/:fileId/versions/:versionId/select` | Yes | Select current version |
| PUT | `/api/v1/files/:fileId/versions/:versionId/chunks/:chunkIndex` | Yes | Idempotent chunk upload |
| GET | `/api/v1/files/:fileId/versions/:versionId/chunks/:chunkIndex` | Yes | Stream confirmed ciphertext |
| GET | `/api/v1/files/:fileId/versions/:versionId/resume` | Yes | Resume state |

Create file:

```json
{"random_file_id":"base64","encrypted_metadata":"base64","folder_id":"uuid"}
```

Create version:

```json
{
  "random_version_id":"base64",
  "chunk_size":8388608,
  "wire_budget":19922944,
  "header_format":"televault-chunk-v1",
  "algorithm":"AES-256-GCM",
  "wrapped_file_key":"base64",
  "encrypted_metadata":"base64"
}
```

Chunk upload headers:

```text
Idempotency-Key: UUID
X-TeleVault-Chunk-Id: base64url 16-byte ID
X-TeleVault-Ciphertext-SHA256: base64 SHA-256
X-TeleVault-Is-Last: true|false
Content-Type: application/octet-stream
```

Resume:

```json
{"next_chunk_index":18,"confirmed_indices":[0,1,17],"missing_indices":[18,19],"conflicts":[],"upload_state":"paused"}
```

Conflict: `409 {"error":{"code":"chunk_conflict","message":"..."}}`.

## Folders

| Method | Route | Auth | Purpose |
|---|---|---|---|
| GET | `/api/v1/folders` | Yes | List encrypted folder metadata |
| POST | `/api/v1/folders` | Yes | Create encrypted folder |
| PATCH | `/api/v1/folders/:folderId` | Yes | Update ciphertext/parent |
| DELETE | `/api/v1/folders/:folderId` | Yes | Delete folder |

## Trash and dedup

| Method | Route | Auth | Purpose |
|---|---|---|---|
| POST | `/api/v1/files/:fileId/trash` | Yes | 30-day soft delete |
| POST | `/api/v1/files/:fileId/restore` | Yes | Restore |
| POST | `/api/v1/trash/purge-due` | Yes | Purge owned due records |
| PUT | `/api/v1/dedup` | Yes | Store per-user 32-byte dedup HMAC |

Purge deletes PostgreSQL records/keys only. Telegram ciphertext remains potentially orphaned because bots cannot guarantee deletion of messages older than 48 hours.

## Status, shares and public previews

| Method | Route | Auth | Purpose |
|---|---|---|---|
| GET | `/api/v1/status` | Yes | Aggregate counts/dates/queue |
| POST | `/api/v1/shares` | Yes | Create expiry/revocation share |
| POST | `/api/v1/shares/:shareId/revoke` | Yes | Revoke |
| GET | `/api/v1/shares/public/:publicId` | Public | Share metadata if active |
| GET | `/api/v1/shares/public/:publicId/chunks/:chunkIndex` | Public | Stream ciphertext if active |

Create share:

```json
{"file_id":"uuid","version_id":"uuid","expires_at":"RFC3339 UTC"}
```

Response includes share IDs and a fragment template, not a key:

```json
{"share_id":"uuid","public_id":"opaque","expires_at":"...","url_fragment_template":"https://.../share/<public_id>#key=<FILE_KEY_ONLY>"}
```

The client replaces `<FILE_KEY_ONLY>` locally. The backend never accepts the key. Expired/revoked shares return 404.

## Health

## Index snapshots

| Method | Route | Auth | Purpose |
|---|---|---|---|
| POST | `/api/v1/index-snapshots` | Yes | Store client-built encrypted snapshot |
| GET | `/api/v1/index-snapshots` | Yes | List snapshot metadata |
| POST | `/api/v1/index-snapshots/:snapshotId/pin` | Yes | Record Telegram pin IDs |

| Method | Route | Auth | Purpose |
|---|---|---|---|
| GET | `/health` | No | Liveness |
