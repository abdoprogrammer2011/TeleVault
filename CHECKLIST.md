# TeleVault Master Checklist

Status legend:
- `[x]` Done and verified locally (command/test/manual evidence available in this environment).
- `[~]` Code/config implemented, pending Docker/PostgreSQL/Flutter/Telegram SDK/runtime verification.
- `[ ]` Not implemented yet.

### 0. Design (deliver, then stop for approval)

- [~] System architecture and streaming flow
  Status: partially present in docs/ARCHITECTURE.md; consolidated review and approval pending.
- [~] Key hierarchy explanation and diagram
  Status: key hierarchy is documented; formal consolidated design review and approval pending.
- [~] Encrypted chunk and snapshot format, versioned
  Status: chunk format is documented and snapshot format is described; formal consolidated design review pending.
- [~] PostgreSQL schema
  Status: migrations exist but a consolidated schema review and runtime verification are pending.
- [x] REST API specification (requests, responses, errors, auth)
  Verified: docs/API.md was reconciled against 33 Fastify routes in backend/src/server.ts; backend TypeScript build passed.
- [~] Threat model, including: web client trusts the server to deliver unmodified JavaScript; metadata the server can still see; residual risks
  Status: partial threat-model text exists in docs/ARCHITECTURE.md; consolidated approval pending.

### 1. Setup

- [~] Monorepo with one Flutter app (Web, Android, Windows) and a Node.js + TypeScript (Fastify) backend
  Status: repository structure exists, but Flutter targets are not SDK-built/verified.
- [x] PostgreSQL with migrations
  Verified: Docker Compose stack started; migration runner tracked 001_phase1.sql, 002_phase2.sql, 003_phase4.sql, and 004_phase1_hardening.sql; PostgreSQL reported 17 public tables.
- [x] Docker Compose
  Verified: `docker compose config` passed, stack started, postgres became healthy, and backend `/health` returned `{ok:true}`.
- [x] `.env.example`; bot token only in backend environment
  Verified: root .env.example exists and repository search found TELEGRAM_BOT_TOKEN only in backend config/Docker; docker compose config passed.
- [~] CI running lint and tests
  Status: GitHub Actions workflows exist; local execution unavailable.

### 2. Accounts

- [x] Sign up and login
  Verified: backend Docker runtime returned a user_id for registration and a 900-second access token for login against PostgreSQL.
- [~] Login password separate from encryption password
- [~] TOTP 2FA with backup codes
- [~] Refresh token rotation and session revocation
- [~] Rate limiting and input validation on all endpoints
- [~] Users can never access each other's data (tested)

### 3. Telegram linking

- [~] One-time expiring code via `t.me/<BOT>?start=<code>`
- [~] `chat_id` stored after `/start`
- [~] Webhook verified with `X-Telegram-Bot-Api-Secret-Token`
- [~] Unlink and relink; blocked bot handled
- [~] Telegram adapter layer with `.env` toggle for a Local Bot API Server (up to 2 GB)

### 4. Encryption

- [~] Audited libraries only, no custom cryptography
- [~] Random 256-bit Master Key (MK)
- [~] MK wrapped by Argon2id key from the encryption password
- [~] MK also wrapped by a Recovery Key shown once
- [~] Random File Key per file version, wrapped by MK
- [~] AES-256-GCM per chunk, unique 96-bit nonce
- [~] AAD binds file ID, chunk index and last-chunk flag
- [~] Encrypted file names, MIME types and metadata
- [~] Versioned chunk header with random file and chunk IDs
- [~] Compression only for allow-listed text types or by user option
- [~] Encryption password change without re-uploading files
- [x] Tests: tampering, reordering, truncation and wrong password all fail safely
  Verified: 4 AES-GCM Vitest cases passed locally.

### 5. Upload and download

- [~] Encrypted chunks of at most 19 MB including overhead
- [~] Chunk size stored per file version
- [~] Streaming end to end; no whole file in RAM on client or server
- [~] Web encryption in a JavaScript Web Worker with WebCrypto
- [~] Per-chat queue respecting `429 retry_after`
- [~] Resume interrupted uploads and downloads
- [~] DB stores chunk order, `file_id`, `message_id`, ciphertext hashes, encrypted metadata
- [~] Web downloads stream to disk; size limit documented for unsupported browsers
- [~] SHA-256 integrity check after restore
- [~] File list with progress, errors and retry

### 6. Disaster recovery (part of Phase 1)

- [~] Encrypted index snapshot with wrapped MK, KDF parameters, wrapped File Keys and manifest
- [~] Snapshot built on the client, chunked if large, pinned in the chat
- [~] Manual and periodic snapshots
- [~] Restore tool using only the Recovery Key and Telegram chat export/messages
- [ ] Test: delete the database, restore everything, hashes match

### Phase 1 gate

- [~] Upload → restore → hash match on Web
- [~] Same on Android
- [~] Same on Windows
- [ ] All tests pass and I approved Phase 1

### 7. Phase 2: Organization

- [~] Virtual folders with encrypted metadata
- [~] Client-side search
- [~] Per-user deduplication with HMAC-SHA256 using a subkey from MK
- [~] File versions
- [~] 30-day trash and purge
- [~] UI and docs explain that the bot cannot delete messages older than 48 hours, so purged blobs may stay in the chat

### 8. Phase 3: Automatic backup

- [~] Android: folder selection, WorkManager, Wi-Fi only and charging options, permissions
- [~] Windows: folder watcher, system tray, start with Windows option
- [~] Secure key storage on device for unattended backup
- [~] Pause, resume, failure notifications
- [~] Web stays manual only

### 9. Phase 4: Extras

- [~] Share links with expiry and revocation
- [~] Only the File Key in the URL fragment `#key=`, never the MK
- [~] Previews for images, PDF and video
- [~] Storage and status dashboard
- [~] Bot commands `/status` and `/last`

### 10. UI / UX

- [~] Arabic (RTL) and English (LTR), fully localized
- [~] Dark and light mode
- [~] Responsive on phone, tablet and desktop
- [~] Onboarding that explains the Recovery Key and what happens if it is lost
- [~] Empty, loading, offline and error states

### 11. Release

- [~] Security review against the threat model
- [~] Dependency audit; no secrets or plaintext in logs or repo
- [ ] Large-file and interrupted-network tests
- [~] HTTPS, security headers and Content-Security-Policy
- [~] Database backup and restore procedure
- [~] Production `docker-compose.yml` and deployment steps
- [ ] Signed Android APK/AAB
- [ ] Windows installer
- [x] `README.md`, user guide (Arabic and English), recovery guide
  Verified: README and three guides exist and are statically reviewed.
