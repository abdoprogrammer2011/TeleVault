# Deploy TeleVault Web to Vercel

This guide deploys the **Flutter Web client** to Vercel. TeleVault's Fastify backend requires PostgreSQL and Telegram streaming/background processes; it is not a Docker Compose application and should not be assumed to run unchanged on Vercel serverless functions.

## 1. Deploy the backend separately

Deploy `backend/`, PostgreSQL, and its persistent environment to a platform that supports containers or a long-running Node process (for example Docker-capable hosting or a VM/container platform).

Before deploying the Web client:

1. Configure production PostgreSQL.
2. Run the migrations in `backend/migrations/` in filename order.
3. Set backend-only secrets in the backend host:
   - `DATABASE_URL`
   - optional `DATABASE_SSL_CA` (Supabase CA PEM or base64-encoded PEM)
   - `DATABASE_SSL_ALLOW_INSECURE=false` (do not enable in production)
   - `JWT_SECRET`
   - `REFRESH_SECRET`
   - `TOTP_MASTER_KEY`
   - `TELEGRAM_BOT_TOKEN`
   - `TELEGRAM_WEBHOOK_SECRET`
   - `TELEGRAM_BOT_USERNAME`
   - `CORS_ORIGIN`
   - `PUBLIC_APP_URL`
   - optional Local Bot API variables
4. Configure the public Telegram webhook to `https://<backend-host>/api/v1/telegram/webhook`.
5. In Wasmer, set `CORS_ORIGIN=https://televault-app.vercel.app` (the exact browser origin, without a trailing slash or path). Also set `PUBLIC_APP_URL=https://televault-app.vercel.app` so generated share links use the deployed frontend.
6. Flutter Web sends refresh requests with credentials and also persists its rotated session token through `flutter_secure_storage`'s experimental WebCrypto-backed storage. The latter is encrypted at rest but remains accessible to same-origin scripts; keep the Vercel origin trusted and never persist encryption passwords, recovery keys, or the unlocked master key.

Never put `TELEGRAM_BOT_TOKEN`, webhook secrets, JWT secrets, or TOTP keys in Vercel `NEXT_PUBLIC_*` variables or Flutter `--dart-define`.

## 2. Build Flutter Web

The automated production deployment is `.github/workflows/deploy-flutter-web.yml`. On pushes to `main` that change `flutter/**` or the workflow itself (or when manually dispatched), it pins Flutter `3.50.4` on stable, builds `flutter/build/web` with the production API URL, packages that output using Vercel's Build Output API, and deploys it with the Vercel CLI.

The workflow requires these GitHub Actions repository secrets:

- `VERCEL_TOKEN` — a Vercel token allowed to deploy this project.
- `VERCEL_ORG_ID` — the Vercel team/user ID that owns the project.
- `VERCEL_PROJECT_ID` — the Vercel project ID for `televault-app`.

Configure `televault-app.vercel.app` as a production domain on that Vercel project. `TELEVAULT_API_URL` is intentionally a public build-time URL, not a secret; the workflow sets it to `https://televault.wasmer.app`.

For a manual/local build:

```bash
cd flutter
flutter pub get
flutter build web --release --dart-define=TELEVAULT_API_URL=https://api.example.com
```

The build output is `flutter/build/web/`.

The workflow deploys a prebuilt static output. If configuring the Vercel project manually, use:

- Root directory: repository root
- Framework preset: Other

The deployment workflow generates `.vercel/output/static` and `.vercel/output/config.json` on the runner; do not commit generated Flutter or Vercel output.

Option B — Vercel build command:

Vercel does not guarantee a Flutter SDK in every environment. A custom build command can install Flutter, but that is a build-system choice and must be tested. Example Linux build command concept:

```bash
curl -L https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.29.0-stable.tar.xz -o /tmp/flutter.tar.xz
tar xf /tmp/flutter.tar.xz -C /tmp
export PATH="/tmp/flutter/bin:$PATH"
cd flutter
flutter config --no-analytics
flutter pub get
flutter build web --release --dart-define=TELEVAULT_API_URL="$TELEVAULT_API_URL"
```

Pin and verify the Flutter SDK URL/version rather than relying on an untested moving URL. Vercel build images and download availability can change.

Recommended Vercel project settings:

- Root Directory: `flutter`
- Build Command: tested custom Flutter build command
- Output Directory: `build/web`
- Install Command: leave empty or use a version-pinned bootstrap script

If using a custom build command, prefer a repository script and test it locally or in CI.

## 3. Configure the API URL

The Flutter app reads `TELEVAULT_API_URL` through `String.fromEnvironment`. Supply it at build time:

```bash
flutter build web --release --dart-define=TELEVAULT_API_URL=https://api.example.com
```

The GitHub workflow supplies `https://televault.wasmer.app` directly at build time. This is a public client API origin, not a secret.

## 4. SPA routing

The deployment workflow's Build Output API config first checks the static filesystem, then falls back to `index.html` for SPA routes. No checked-in `vercel.json` is needed; adding one could interfere with the prebuilt static output.

Do not rewrite API traffic to Flutter; API requests go directly to Wasmer and rely on the backend CORS allowlist.

## 5. Telegram webhook and HTTPS

Set Telegram's webhook to the separately hosted backend HTTPS URL. Telegram does not call the Vercel-hosted Flutter app for webhook processing.

## 6. Security checks

- Add CSP/Trusted Types carefully; Flutter Web output and worker paths must be tested.
- Ensure HTTPS, secure cookies, CORS allowlist, and webhook secret.
- The Web client trusts the origin/CDN to deliver unmodified JavaScript.
- Keep bot/API credentials backend-only.
- Test Worker loading and static asset paths from the Vercel HTTPS origin.

## 7. Local validation

```bash
docker compose config
cd backend && npm ci && npm run build && npm test
flutter pub get
flutter build web --release --dart-define=TELEVAULT_API_URL=http://127.0.0.1:3000
```

If Flutter is unavailable, Vercel/Flutter build verification remains pending.

## 8. Backend-on-Vercel caveat

Fastify streaming upload, PostgreSQL, Telegram multipart, temporary disk use, and webhook long-running behavior may require adaptation for serverless limits. Do not claim backend parity until routes, binary parsers, streaming, timeouts, cold starts, and PostgreSQL pooling are tested on the chosen platform.
