# TeleVault UI/UX Design Specification

## 1. Design intent

TeleVault is a zero-knowledge vault, not a generic cloud-drive shell. The interface should feel calm, exact, and forensic: encrypted material is presented as an understandable lifecycle (prepare, seal, transfer, verify) while plaintext metadata remains only on the unlocked client. The strongest visual moment is the segmented **Sealing Progress** bar: each chunk visibly changes from waiting to encrypting to uploading to verified.

The design uses one shared token/component library and three deliberately different layouts:

- **Web:** broad workspace, persistent rail/sidebar, table/grid, details panel, and bottom-right transfer dock.
- **Android:** thumb-first bottom navigation, floating upload action, compact transfer card, sheets, long press, and edge-to-edge safe areas.
- **Windows:** dense two/three-pane shell, native-feeling command bar, resizable panes, table-first navigation, contextual menus, and keyboard shortcuts.

No layout is a stretched copy of another. Below 720 px on Web, the Web shell switches to Android-style bottom navigation and sheets, not an iOS-looking mobile dashboard.

## 2. Scope and implementation status

### MVP from the current repository

- Persistent login/refresh session restoration.
- Vault unlock with the encryption password. Encryption password, Recovery Key, and raw MK are never persisted.
- Telegram one-time link URL, 10-minute expiry countdown, polling, pending/linked/expired/revoked state, copy, and open actions.
- Files, folders, client-side search over decrypted metadata, versions, trash, and restore.
- 8 MiB plaintext chunk uploads. Ciphertext is capped at 19 MiB; Fastify request bodies are capped at 20 MiB.
- Honest progress, 429/network retry handling, best-effort cancel, and confirmed-byte accounting.
- Share links in `#key=<File Key only>` form, with expiry and revocation.

### Phase 2+ / Future

The following features exist only partially or are not ready for product UI and must not block MVP approval:

- 2FA setup/entry and backup codes.
- Windows native tray icon/flyout and snap layouts.
- Android ongoing foreground notification with pause/cancel.
- Index snapshot creation and the offline/disaster-recovery wizard.
- Biometric unlock beyond platform-enablement experiments.
- PWA/offline automatic backup: **unsupported**. A PWA is never a background backup worker.

2FA, backup codes, snapshots, and recovery are backend-adjacent capabilities already present in some routes, but a complete Flutter UX and verification are not complete. They appear in the compact state matrix, not in the MVP flow acceptance gate.

### Automatic Backup Scope

**Web and PWA:** manual upload only. No background automatic backup, no watched folders, and no folder scheduling. The UI must state this explicitly.

**Android:** [Phase 3] automatic backup is Android-specific. Scope includes selected folders, schedule/periodicity, charging/unmetered constraints, pause/resume, active transfer state, and history.

**Windows:** [Phase 3] automatic backup is Windows-specific. Scope includes watched folders, schedule/conditions, app-start behavior, history, pause/resume, system tray controls, and native notifications.

An Android foreground notification and Windows tray icon are Future tags until crash-safe startup, native lifecycle, and CI smoke verification exist.

## 3. Contract reconciliation and review flags

This specification reconciles the user-provided master prompt with the repository rather than assuming an implementation that is not present.

### Confirmed contracts

| Area | Contract |
|---|---|
| Auth | Login password and encryption password are separate. |
| Key hierarchy | Random 256-bit MK -> password-wrap envelope and Recovery-Key-wrap envelope -> random File Key per version -> AES-256-GCM chunks. |
| Chunk boundary | 8 MiB plaintext target; 19 MiB ciphertext wire cap; 20 MiB HTTP body cap. |
| Envelope overhead | Current `chunkEnvelopeOverheadBytes = 95` must remain validated against the actual header/AAD/tag format. |
| Telegram | Bot token and webhook secret remain backend-only. Webhook uses `X-Telegram-Bot-Api-Secret-Token`. |
| Share | Backend receives file/version/expiry only. File Key is added to `#key=...` by the client and never sent in the request or logged. |
| Trash | 30-day purge removes PostgreSQL records/keys, while Telegram ciphertext may remain orphaned; Telegram bots cannot reliably delete messages older than 48 hours. |
| Privacy | File names, MIME types, login password, encryption password, MK, File Keys, recovery key, and share keys never become Telegram bot-message or server metadata. |
| Notifications | Lock-screen notifications and bot messages show counts/status only, never file names or paths. |

### Contract mismatches requiring review before UI implementation

1. **Master prompt file absent:** `TeleVault_MASTER_PROMPT.md` is not in the current repository. The supplied prompt and repository docs are the source of truth for this spec.
2. **Chunk example mismatch:** `docs/API.md` contains a create-version example with `chunk_size: 4096`, but runtime code and tests use 8 MiB. The canonical value must become `8 * 1024 * 1024` in UI/docs only after the API docs are corrected.
3. **Web encryption mismatch:** `docs/ARCHITECTURE.md` requires a dedicated JavaScript Web Worker/WebCrypto path. The current Flutter Web code uses the asynchronous `cryptography` WebCrypto implementation rather than a JavaScript Worker. The UI can remain identical, but Web large-file jank and Worker acceptance remain unresolved.
4. **TOTP status:** backend setup/enable routes exist, but complete UI, backup-code UX, and [2FA] verification are not MVP complete.
5. **Snapshot status:** snapshot backend routes exist, but client-built encrypted snapshot and recovery flow are not complete. They remain Future.
6. **Native backup status:** Android WorkManager/folder rules and Windows watcher/tray code exist only partially and are not crash-/battery-/permission-verified.
7. **Trash caveat:** purge status must describe PostgreSQL deletion and possible Telegram orphan ciphertext in plain language; it must not promise guaranteed Telegram deletion.
8. **Cancel semantics:** cancellation aborts the client request, but a backend-confirmed/in-flight chunk may continue Telegram delivery. UI copy must use "cancelled locally" and never claim remote rollback.

No UI implementation should proceed until these mismatches are acknowledged or corrected.

## 4. Tokens

### Color system

Existing repository colors differ from this brief. The implementation should migrate the app from the current teal-derived theme to the product tokens below before visual code work.

| Role | Light | Dark | Usage |
|---|---|---|---|
| Background | `#F3F6FA` | `#0E1528` | Page canvas |
| Surface | `#FFFFFF` | `#18223B` | Cards and panels |
| Text primary | `#101A33` | `#EAF0FA` | 12 px and above |
| Primary fill | `#2F5BEA` | `#2F5BEA` | Buttons, focus/selection; dark mode pairs with white or near-white text |
| Primary text | `#2549C4` | `#7FA2FF` | Links, state text, icon text |
| Success fill/text | `#087761` | `#72D6C0` | Verified/linked text and badges |
| Warning fill/text | `#7A4D00` | `#FFD48A` | Pending/expiry/rate-limit state |
| Danger fill/text | `#A91F36` | `#FF9AA8` | Destructive/error state |
| Disabled text | `#69758A` | `#93A1BA` | Non-interactive text, 12 px minimum |
| Border | `#CBD5E1` | `#34445F` | Separators and controls |
| Focus ring | `#2549C4` / 2 px | `#7FA2FF` / 2 px | Keyboard and programmatic focus |

Primary `#2F5BEA`:

- on `#F3F6FA`: 5.09:1
- on `#FFFFFF`: 5.52:1
- on `#0E1528`: 3.29:1, not acceptable for 12 px text
- on `#18223B`: 2.86:1, not acceptable for 12 px text

For this reason, use `#2549C4` for small text on light surfaces and `#7FA2FF` for small text on dark surfaces. `#2F5BEA` remains a filled control where the text/icon contrast is checked (white text is 5.52:1).

### WCAG AA audit

| Original token | Light `#F3F6FA` / `#FFFFFF` | Dark `#0E1528` / `#18223B` | Decision |
|---|---|---|---|
| `#2F5BEA` | 5.09 / 5.52; passes small text | 3.29 / 2.86; fails small text | Use as fill with white/near-white text; use text tokens above for small text |
| `#17A589` | 2.86 / 3.10; fails small text | 5.86 / 5.09; passes | Use light-mode text `#087761`; use dark-mode text `#72D6C0` |
| `#D98A00` | 2.55 / 2.77; fails small text | 6.56 / 5.70; passes | Use light-mode text `#7A4D00`; use dark-mode text `#FFD48A` |
| `#D93A4C` | 4.16 / 4.51; fails 12 px on `#F3F6FA`, passes on white | 4.03 / 3.50; fails 12 px on both | Use light text `#A91F36`; use dark text `#FF9AA8` |

Light-mode success/warning/danger badges use a pale surface plus the adjusted text color and an icon. Dark-mode badges use the surface tint plus the adjusted text token. A filled danger button may use `#A91F36` with white text (verify at implementation).

Disabled controls must not be the only form of disabled indication. Keep the native disabled state, add text or tooltip, and preserve the same status icon when relevant. `#69758A` on `#F3F6FA` is 4.29:1; it is used only for disabled text, with at least 4.5:1 preference on `#FFFFFF` (4.65:1). `#93A1BA` passes on both dark surfaces.

### Typography

- Font: IBM Plex Sans Arabic and IBM Plex Sans, bundled and mixed-direction capable.
- 12 / 14 / 16 / 20 / 24 / 32 px only.
- Tabs/labels: 14 px semibold.
- Body: 14 px regular, 20 px line-height.
- Data: 14 px tabular numerals.
- Page title: 24 px semibold.
- Hero/empty-state title: 32 px semibold.
- Minimum 48 dp touch target on Android; 44 px desktop minimum for primary controls.

### Shape, spacing, blur

- Spacing: 4, 8, 12, 16, 24, 32 px/dp.
- Inputs: 10 px radius.
- Cards: 14 px radius.
- Sheets/dialogs: 22 px radius.
- Chips/status: pill radius.
- Blur only: sidebar, top bar, flyouts, and sheets. Never list rows or stacked surfaces.
- Effects setting: Auto / Full / Reduced. Reduced uses solid surfaces. Auto reduces or removes blur when frame performance falls.

### Motion

- Press/hover: 120 ms.
- Flyout/menu: 200 ms.
- Sheet/page transition: 300 ms.
- Enter ease-out; exit ease-in.
- Transform/opacity only.
- Success uses a short lock-closing animation.
- No endless decorative motion.
- Respect reduced motion and OS high-contrast settings.

## 5. Segmented Sealing Progress

Each encrypted upload chunk uses one segment with four states:

```text
[Waiting  ][Encrypting][Uploading][Verified ]
 [Queued  ][Sealing  ][Sending ][Confirmed]
```

Required data:

- File name (client-decrypted display name)
- Current chunk index and total chunk count
- Confirmed bytes / total bytes
- Transfer speed MB/s
- Remaining estimate
- Retry count
- Telegram 429 retry wait, if applicable
- Cancel action

Encryption and confirmed-upload bytes update at 120 ms intervals; a terminal state updates immediately. The progress bar is not a simulated number. Confirmed bytes include only server-confirmed chunks. It must disclose that cancel is best-effort and an in-flight chunk may continue.

At completion: lock-closing success, SHA-256 integrity status, and "Upload complete".

At failure: retryable stage, missing/interrupted chunk, Details disclosure, retry/cancel. No raw backend code as the primary message.

## 6. Information architecture

### Public pages

1. Landing
2. How encryption works
3. Login
4. Sign up
5. Share-link recipient viewer

### Authenticated MVP sitemap

```text
Vault
├── Files
│   ├── Folder
│   ├── File details
│   ├── Preview
│   └── Versions
├── Upload / Transfers
├── Telegram
├── Search
├── Trash
├── Shares
├── Dashboard
├── Security
└── Settings
```

The existing `main.dart` destinations are Files, Upload, Telegram, Security, Search, Versions, Backup, and Dashboard. The design keeps those MVP entry points but renames "Upload" to "Transfers" in the broader workspace while retaining an upload action. "Folders" is a scoped view under Files. "Shares" and "Trash" remain reachable from Files/primary navigation.

## 7. Core MVP flows

### 7.1 Login / Restore / Unlock

**Flow:**

1. Session restore skeleton.
2. If no session: login email and login password.
3. If TOTP exists: [Phase 2+] TOTP/backup code input.
4. If a restored session contains only wrapped-MK metadata: show account identity and request encryption password again.
5. Unlock MK locally.
6. Vault opens.

Never prefill or persist encryption password or Recovery Key. Sign Out clears access/refresh/user metadata and in-memory MK/File Keys.

**Web wireframe**

```text
+--------------------------------------------------------------+
| LOGO   TeleVault                 EN  /  AR   Light / Dark     |
+--------------------------------------------------------------+
|                   +--------------------------------+          |
|                   | Unlock your vault              |          |
|                   | account@example.com            |          |
|                   | [ Encryption password        ] |          |
|                   | [ Unlock vault               ] |          |
|                   | Session is restored.           |          |
|                   | Encryption password is not saved|          |
|                   | [ Sign out ]                   |          |
+--------------------------------------------------------------+
```

**Android**

```text
+------------------------------+
| TeleVault                    |
| Unlock your vault            |
| account@example.com          |
| [ Encryption password      ] |
| [ Unlock vault             ] |
|                            |
| Sign out                   |
+------------------------------+
```

**Windows**

```text
+--------------------------------------------------------------+
| TeleVault  -  Unlock                         -  □  ×        |
+--------------------------------------------------------------+
|  + account@example.com                                        |
|  | Encryption password                                         |
|  | [ Unlock vault ]                                            |
|  | Session restored; password was not saved.                   |
+--------------------------------------------------------------+
```

### 7.2 Link Telegram

**Flow:**

1. Create one-time link, 10-minute expiry.
2. Show exact `https://t.me/<bot>?start=<code>` link.
3. Copy and Open in Telegram actions.
4. Pending state polls every 4 seconds.
5. Linked state replaces link with Linked badge and exact linked timestamp.
6. Expired state offers Generate new link.
7. Error states identify blocked bot, no internet, server down, and expired code.

**Web**

```text
+--------------------------------------------------------------+
| Telegram                                                     |
| [Linked / Pending / Unlinked / Expired]                      |
|                                                              |
| https://t.me/TeleVaultBot?start=...                           |
| [ Copy ]  [ Open in Telegram ]                                |
| Expires in 08:42                                              |
| Waiting for confirmation...                                  |
| Last checked: 12:42:09                                       |
+--------------------------------------------------------------+
```

**Android**

```text
+------------------------------+
| Telegram                     |
| [PENDING] 08:42 left         |
| [Link card]                  |
| https://t.me/...             |
| [Copy] [Open in Telegram]    |
| Last webhook check: Now      |
| [Refresh] [Cancel]           |
+------------------------------+
```

**Windows**

```text
+----------------------------------------------------------------+
| Telegram                         [Generate link] [Unlink]       |
| Status: Pending | 08:42 left                                  |
| Exact link: https://t.me/...                                   |
| [Copy] [Open] [Refresh status]                                |
| Latest: waiting for /start at 12:42                            |
+----------------------------------------------------------------+
```

QR codes are [Web/Desktop enhancement]: a QR may be displayed beside the exact URL, but the copyable URL is always present.

### 7.3 Files

**Web:** persistent rail, top search/breadcrumb, table/grid toggle, right details panel, drag-and-drop full-page overlay, right-click/more menu.

**Android:** compact file cards/list, bottom sheet details, long press multi-select, pull to refresh, thumb-friendly action row.

**Windows:** navigation rail, three-pane layout (folders/detail/preview), dense sortable table, Explorer drag/drop, context menu, shortcuts.

**Web wireframe**

```text
+-- Rail --+---------------- Main Workspace -----------------+ Details
| Files    | Search/ Breadcrumb      [Grid] [List] [Upload]   |
| Upload   | ------------------------------------------------ |
| Telegram | [ ] Name           Size  Modified  Status         |
| Security | [ ] April Report   2 MB  Today     [Verified]    |
| Search   | [ ] 2026 Archive   3 GB  Mon       [Uploading]   |
| Trash    |                                                  |
| Shares   |                                                  |
+----------+--------------------------------------------------+
```

Encrypted metadata means the server only sees opaque IDs and encrypted folder/file metadata. Search is local and never sends names/query text.

### 7.4 Upload + Transfer Tray

The upload picker creates a new encrypted version and bounded 8 MiB plaintext chunks. It may be tested as multiple files later, but each file uses one distinct progress card.

**Actions:** Pause/Resume is only if backend resume is fully implemented; cancellation is the MVP-safe action.

**MVP transfer card**

```text
April Report.pdf
Chunk 12/42 | 96.0 MB / 336.0 MB
Sealing: [done][done][sending][waiting]...
9.2 MB/s | 26s left | Retries 1
[Cancel locally]
Confirmed chunks remain in the vault until Telegram or server cleanup; cancel is not rollback.
```

**Web:** docked bottom-right 420 px maximum, maximizable drawer. Opening Transfer page is via dock.

**Android:** compact card above bottom navigation or modal bottom sheet, with 48 dp actions and light haptic feedback.

**Windows:** transfer pane or resizable bottom pane, native table of active/paused/failed items.

Closing the Web tab during a transfer requires a browser confirmation warning. Android/Windows in-app navigation warns but never promises that background transfer survives process termination.

**429 behavior:** show the exact retry countdown where possible, preserve chunk idempotency, and show retries in the transfer card.

**Cancel behavior:** exact copy: "Cancelled locally. An in-flight chunk may still finish sending to Telegram." Offer Retry upload (new version) but do not claim deletion of already sent ciphertext.

### 7.5 Shares

**MVP flow:**

1. Select file/version.
2. Enter expiry (default 24 hours).
3. Generate public share metadata.
4. Read File Key locally and place it only in the URL fragment.
5. Show exact share URL, copy/open/revoke actions, countdown, and revoked/expired state.

No share File Key is sent to the backend. A share key copied or downloaded by the recipient remains usable until the ciphertext and key are destroyed. Revocation cannot revoke a locally downloaded copy.

**States:** Active, Expiring, Expired, Revoked, Offline, unavailable recipient link.

## 8. Compact state matrix for remaining MVP and Future screens

| Surface | Default | Loading | Empty | Partial/Offline | Error | Success/Disabled |
|---|---|---|---|---|---|---|
| Splash/session restore | Brand mark + restore skeleton | Skeleton, no secret fields | N/A | Offline if cached session; still require network refresh | Session expired; Sign in | Restored, unlock vault |
| Sign up | Email/login password/encryption password/Recovery Key | Creating account | N/A | Unsaved draft warning | Field-level validation | Recovery Key confirmation |
| Recovery Key reveal | Masked until confirm; copy/download | Generating | N/A | Warn if download unavailable | Clipboard/download failure | One-time reveal acknowledged |
| Vault unlock | Account, encryption password | KDF progress | N/A | Offline cached unlock if implemented | Wrong encryption password | Vault unlocked |
| Telegram | Status, exact link/actions | Checking | Unlinked | Pending polling/slow network | Bot blocked/expired/server down | Linked |
| Search | Local search field/results | Skeleton | No matches | Results may be stale | Metadata decrypt failure | Clear filters |
| Folder | Breadcrumb/list | Skeleton | Create folder | Decrypt error on one folder | Rename/move failure | Folder created |
| File details | Decrypted metadata locally | Skeleton | N/A | Preview unavailable | Integrity failure | Verified |
| Versions | Table/card of versions | Skeleton | No prior versions | Some chunk metadata missing | Conflict or missing chunk | Version selected |
| Trash | Purge countdown | Skeleton | Trash empty | Partial purge | Revived metadata conflict | Restored/purge-scheduled |
| Permanent purge | Confirm 30-day/purge caveat | Purging | N/A | Some records may fail | Telegram orphan warning | PostgreSQL records purged |
| Shares | Active share list/link | Skeleton | No shares | Public endpoint offline | Expired/revoked not found | Link copied/revoked |
| Recipient share | Link validation | Ciphertext metadata skeleton | N/A | Offline preview limitation | Invalid/expired/revoked key | Preview/download |
| Dashboard | Counts/status | Skeleton | No files | Partial status | Server unavailable | Refreshed |
| Settings | Language/theme/storage | Applying | N/A | Local storage unavailable | Save failure | Saved |
| 2FA [Future] | Setup status | QR setup | No methods | N/A | Wrong code/recovery | Enabled |
| Backup [Future] | Web manual-only; native rules | Initializing | No watched folders | Battery/network pause | Permission/watcher failure | Rule saved |
| Snapshot [Future] | Manual snapshot trigger | Encrypting/uploading | None created | Partial snapshot | Snapshot/restore failed | Snapshot pinned |
| Sessions/devices [Future] | Session list | Loading | Only current session | Server unavailable | Revocation failure | Session revoked |

## 9. Platform layouts

### 9.1 Web / Desktop

**Minimum layout:** 720 px switches to mobile bottom navigation and sheets.

**App shell**

```text
+-------------+----------------------------------------------------+
| collapsed   | Top bar: breadcrumb [search Ctrl+K] user Sign out |
| / expanded  +----------------------------------------------------+
| Files       | Workspace: table/grid                               |
| Transfers   | + details panel 320-360 px                         |
| Telegram    |                                                     |
| Shares      |                                                     |
| Trash       |                                              +------+|
| Settings    |                                              |Dock  ||
+-------------+----------------------------------------------+------+|
```

- Persistent NavigationRail/sidebar at >=900 px.
- Search and breadcrumbs in top bar.
- Right details panel 320-360 px.
- Grid/list toggle.
- Full-page drop zone on drag enter.
- Right-click/more flyouts.
- Transfer dock bottom-right, 340-420 px.
- 1600 px workspace max width.
- Ctrl+K focuses search.

### 9.2 Android

**Shell**

```text
+------------------------------+
| Status/safe area             |
| Breadcrumb/title             |
| Main screen content          |
|                              |
| +--------------------------+ |
| | compact transfer dock    | |
| +--------------------------+ |
| [Files] [Upload] [Telegram]  |
| [Security] [More]            |
+------------------------------+
```

- Bottom navigation: Files, Upload, Telegram, Security, More.
- More exposes Search, Versions, Backup, Dashboard.
- Floating upload action for Files.
- Bottom sheets for details/actions.
- 48 dp targets.
- Safe-area padding and edge-to-edge.
- Pull to refresh.
- Long press multi-select.
- Light haptic feedback.
- Predictive back.
- No wide rail/table stretch.

Home/Backup navigation is [Future] for ongoing native backup. A current Backup page may show manual-only status and placeholder rules on Web, but Android/Windows native behavior remains scoped in Phase 3.

### 9.3 Windows

**Shell**

```text
+----------------------------------------------------------------+
| Custom title bar                    [min] [snap] [close]        |
+----------------------------------------------------------------+
| Command bar: Upload | New folder | Search | ...                 |
+-- Rail ---+------------------- Two/three panes ----------------+
| Files     | Folders | dense table | details/preview             |
| Transfers |                                                   |
| Telegram  |                                                   |
| Shares    |                                                   |
| Trash     |                                                   |
+-----------+---------------------------------------------------+
| Status: linked | Sealing 12/42 | Transfer dock                 |
+----------------------------------------------------------------+
```

- Working native snap layouts are [Future].
- Navigation rail and resizable folder/file/details panes.
- Dense sortable table.
- Ctrl+U Upload, Ctrl+F Search, F2 Rename, Del Trash, Ctrl+A Select all, Esc Cancel/close flyout.
- Context menu and native dialog primitives.
- Windows tray icon is [Future] and must not be initialized until native startup is verified.
- Native toast notifications are [Future] for backup/share/sessions.

## 10. Components

| Component | Behavior |
|---|---|
| `StatusBadge` | Text + icon + adjustable light/dark color pair; never color-only |
| `SealingProgress` | Segmented 4-stage progress with real confirmed bytes |
| `TransferCard` | File name, counts, bytes, speed, ETA, retries, cancel/retry |
| `TransferDock` | Web and Windows desktop live dock; Android compact card/sheet |
| `TelegramLinkCard` | Exact URL, copy/open, countdown, pending/linked/error state |
| `ShareLinkCard` | Exact URL, copy/open/revoke, countdown and revoked/expired state |
| `SecretReveal` | Mask/confirm/copy/download, warning, never persisted |
| `EncryptedFileRow` | Name from local decrypted metadata, size, status, modified date |
| `FileDetailsPanel` | Desktop right pane or Android sheet |
| `FolderBreadcrumb` | Localized, bidirectional, editable overflow |
| `EmptyState` | Icon, clear reason, one primary action |
| `Skeleton` | Surface-shaped content placeholders, no infinite shimmer |
| `ErrorBanner` | Human title, explanation, action, Details disclosure |
| `ConfirmationDialog` | Consequence, cancel/confirm, destructive action last |
| `BottomSheet` | Drag handle, 22 px radius, safe area, keyboard-aware |
| `FlyoutMenu` | 200 ms enter/exit, blur allowed, no nested stacking |
| `OfflineBanner` | Last successful sync/check time and retry action |

## 11. Error language

Every error uses: title, what happened, what to do, primary action, and technical Details. Keep technical codes behind a Details disclosure.

Examples:

| Case | English title | English action |
|---|---|---|
| Wrong encryption password | Encryption password is incorrect | Try again or recover with Recovery Key |
| Session expired | Your session expired | Sign in again |
| Telegram not linked | Telegram is not linked | Generate a link |
| Link expired | Link expired | Generate a new link |
| Bot blocked/rate limited | Telegram could not accept the request | Unblock the bot or wait for the countdown |
| Upload interrupted | Upload stopped before all chunks were confirmed | Retry; confirmed chunks remain |
| Integrity mismatch | File verification failed | Re-download or stop using the copy |
| Browser unsupported | This browser cannot stream downloads safely | Use a supported browser or download with a documented size limit |
| Purge complete | Vault records removed | Telegram ciphertext may remain; manually remove it if possible |
| Both password/key lost | The vault cannot be recovered | Recreate account; existing ciphertext cannot be decrypted |

Arabic is a full translation, not reverse-only English. RTL mirrors navigation, side panels, directional icons, progress direction, and list controls. Arabic/English mixed file names use bidi isolates.

## 12. Accessibility

- WCAG 2.2 AA for text, controls, focus, and target.
- Visible 2 px focus ring.
- 48 dp Android touch targets.
- Screen-reader labels for every icon action and transfer stage.
- Live region for upload, Telegram, and purge status changes.
- Text scaling to 200% without clipped actions.
- No status represented by color alone.
- Keyboard access to files, search, dialogs, menus, details, and transfers.
- Respect OS reduced motion and dark/light mode.
- Drawer/sheet focus traps and restore focus on close.
- QR alternative is always a visible copyable URL.

## 13. Performance and verification

- Target 60 fps with a low-end Android device.
- Virtualize file lists; test 10,000 files.
- Decrypt metadata lazily and cache only per unlocked session.
- Lazy thumbnails and bounded in-memory previews.
- Blur only allowed on top bar, rail/sidebar, flyouts, and sheets.
- Use 120 ms UI flush; do not rebuild for every tiny chunk tick.
- Web encryption should be worker-backed by WebCrypto before large-file acceptance; current implementation is not equivalent to the architecture spec.
- Android native upload progress must remain in isolates/native paths, not full-file UI buffers.
- Unsupported Web downloads must explicitly document their size limit and never show false integrity success.
- Production evidence must include Web load size and startup time.
- Cancel, retry, 429, and lost-response behavior must be tested because an orphan Telegram blob is possible.

## 14. RTL/LTR and theme verification

### First-class verification notes

- Mirror side rail and details panel in RTL.
- Progress segmentation remains logical left-to-right for encryption stages, with direction labels mirrored only where appropriate.
- Breadcrumb separators and back/forward icons switch direction.
- Arabic and English file names use bidi-safe text.
- Date, size, and timer formats localize without layout overflow.
- Light/dark themes use the adjusted text pairs in this document.
- The exact Telegram/share URL remains readable and copyable in both directions.
- Error actions and destructive confirmation order are mirrored in RTL.

### Secondary-flow verification

Verify only after the core MVP flows pass:

- 2FA setup and entry.
- Backup codes.
- Windows tray/snap.
- Android notification/pause/cancel.
- Index snapshot and recovery wizard.
- Share recipient preview.
- Trash purge and 48-hour caveat.
- Desktop keyboard/Explorer behaviors.

## 15. Core MVP approval wireframes

The implementation approval gate is limited to:

1. Login/Restore/Unlock
2. Link Telegram
3. Files/Folders/Search/Versions/Trash
4. Upload and Transfer Tray
5. Create/manage Share

Do not begin all 12 screens × 3 platforms × 9 states. Remaining screens use the compact matrix in Section 8 and expand only after Core MVP approval.

## 16. Acceptance before UI code

- [ ] Core MVP sitemap approved.
- [ ] [Phase 2+ / Future] tags accepted.
- [ ] Automatic Backup scope accepted: Web manual-only; Android/Windows future/native-only.
- [ ] Contract mismatches acknowledged.
- [ ] 8 MiB/19 MiB/20 MiB limits accepted.
- [ ] Light/dark WCAG AA token pairings approved.
- [ ] Segmented sealing progress retained.
- [ ] Blur/effects/motion limits accepted.
- [ ] Web, Android, and Windows remain separate layouts.
- [ ] RTL/LTR and the remaining-screen matrix verified.
- [ ] Cancel/orphan Telegram caveats approved.

## 17. Mismatch summary for approval

Before UI code changes, approve or change these items:

- There is no `TeleVault_MASTER_PROMPT.md` in the repository.
- `docs/API.md` still shows `chunk_size: 4096` in an example.
- Web uses async cryptography package calls instead of a dedicated Web Worker.
- TOTP and snapshots have backend support but incomplete product verification.
- Windows tray/snap and Android foreground notification are not crash-/lifecycle-ready.
- Existing repository theme is teal-derived and will require migration to the requested primary/surface system.
