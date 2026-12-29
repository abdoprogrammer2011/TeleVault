# Publish and Release TeleVault on GitHub

This guide initializes/pushes the repository, protects secrets, runs CI, and uses GitHub Actions artifacts for Android/Windows builds.

## 1. Initialize and review Git

From the repository root:

```bash
git init
git add .
git status
git diff --cached
```

Confirm `.env`, `.env.*`, Android signing files, keystores, and build outputs are not listed. `.env.example` should remain tracked.

Ignored secret examples:

```text
.env
.env.*
!.env.example
*.jks
*.keystore
key.properties
```

Never run `git add -f` for secret files.

Check explicitly:

```bash
git check-ignore -v .env
git check-ignore -v flutter/android/key.properties
git check-ignore -v android/upload-keystore.jks
```

## 2. Create the remote repository

Create an empty GitHub repository, then:

```bash
git branch -M main
git remote add origin https://github.com/<owner>/<repo>.git
git add .
git commit -m "Initial TeleVault repository"
git push -u origin main
```

Do not commit `.env`, bot tokens, passwords, keystores, or signing passwords.

If a secret was committed or exposed, rotate it, remove it from history using an appropriate secret-cleanup process, and force-push only with coordinated team approval.

## 3. Repository variables/secrets

GitHub repository Settings → Secrets and variables → Actions.

Android optional signing secrets:

- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_STORE_PASSWORD`
- `ANDROID_KEY_PASSWORD`
- `ANDROID_KEY_ALIAS`

Backend/deployment secrets must remain in the deployment platform, not GitHub repository variables or Flutter build variables.

Never put Telegram bot tokens or backend JWT/TOTP secrets in Flutter `--dart-define`, GitHub variables used in Web builds, or repository files.

## 4. CI

The repository includes:

- `.github/workflows/ci.yml`
- `.github/workflows/flutter-build.yml`

The CI workflow should run backend build/tests, Compose static config, and Flutter checks. Android/Windows workflow runs Flutter builds and uploads artifacts.

Before relying on workflow builds, verify workflows in a GitHub-hosted runner because the local environment may not have Flutter or Android/Windows toolchains.

## 5. Android signing

Create a release keystore outside the repository:

```bash
keytool -genkey -v -keystore teleVault-release.jks -alias teleVault -keyalg RSA -keysize 2048 -validity 10000
```

Encode it for GitHub:

```bash
base64 -w0 teleVault-release.jks
```

Store the output only in `ANDROID_KEYSTORE_BASE64`. Store passwords/alias in matching GitHub secrets. The workflow decodes the keystore to `flutter/android/upload-keystore.jks` and writes `flutter/android/key.properties` with:

```text
storePassword=...
keyPassword=...
keyAlias=...
storeFile=upload-keystore.jks
```

Verify `flutter/android/app/build.gradle` uses these properties for release signing.

## 6. Android and Windows artifacts

Trigger `.github/workflows/flutter-build.yml` from `main`/`master`, or run it manually with workflow dispatch.

Artifacts:

- `televault-android-release`
  - APK
  - App Bundle
- `televault-windows-release`
  - `televault-windows-release.zip`

The Windows ZIP contains the complete Flutter Release folder, including
`televault.exe`, `flutter_windows.dll`, `data/`, and plugin DLLs such as
`flutter_secure_storage_windows_plugin.dll`. Unzip the archive into one
directory and run `televault.exe`; do not extract only `televault.exe`.

Download artifacts from Actions → workflow run → Artifacts.

APK/AAB and Windows installers/signing remain platform-release processes and must be validated on real devices/toolchains.

## 7. Backend deployment

GitHub Actions can build/test code, but production backend deployment should use the deployment platform's managed container/VM workflow. Required components:

- Fastify backend
- PostgreSQL
- persistent migrations
- HTTPS
- Telegram webhook secret
- bot token backend-only

Set Telegram webhook after the backend public HTTPS URL is known:

```text
https://<backend-host>/api/v1/telegram/webhook
```

Configure Telegram webhook secret separately using the Telegram API and backend environment.

## 8. GitHub Pages alternative for Flutter Web

GitHub Pages can host prebuilt Flutter Web static files, but SPA routing and custom domains require repository/Pages configuration. Do not use Pages for Fastify/PostgreSQL backend hosting.

A Pages deployment from an Actions artifact would require a workflow that:

1. Checks out.
2. Installs Flutter.
3. Builds `flutter/build/web`.
4. Uploads `flutter/build/web`.
5. Deploys Pages via `actions/deploy-pages`.

This repository's existing Flutter build workflow uploads Android/Windows artifacts and does not claim Pages deployment.

## 9. Pre-push checklist

```bash
git status
git check-ignore -v .env
git check-ignore -v flutter/android/key.properties
git diff --check
```

Backend:

```bash
cd backend
npm ci
npm run build
npm test
npm run check:migrations
```

Compose:

```bash
docker compose config
```

Never print `.env` contents in terminal output or CI logs.
