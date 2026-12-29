import Fastify from "fastify";
import cors from "@fastify/cors";
import cookie from "@fastify/cookie";
import jwt from "@fastify/jwt";
import multipart from "@fastify/multipart";
import rateLimit from "@fastify/rate-limit";
import crypto from "node:crypto";
import { Readable } from "node:stream";
import { config } from "./config.js";
import { pool } from "./db.js";
import {
  decryptTotpSecret,
  encryptTotpSecret,
  hashPassword,
  passwordHashNeedsRehash,
  PasswordHashUnavailableError,
  sha256,
  totpSecret,
  verifyPassword,
  verifyTotp,
} from "./auth.js";
import { TelegramBotAdapter } from "./telegram.js";
import { validateRegistrationRequest } from "./registration_validation.js";
import { skipEmptyJsonBodyParsing } from "./empty_json_body.js";
import { resolveTelegramLinkStatus } from "./telegram_link_status.js";

if (!config.databaseUrl || !config.jwtSecret || !config.refreshSecret) {
  throw new Error("DATABASE_URL, JWT_SECRET, and REFRESH_SECRET are required");
}

const app = Fastify({ logger: true, bodyLimit: 20 * 1024 * 1024 });
const refreshCookieOptions = {
  httpOnly: true,
  secure: process.env.NODE_ENV === "production",
  sameSite: process.env.NODE_ENV === "production" ? "none" as const : "lax" as const,
  path: "/api/v1/auth",
  maxAge: 30 * 24 * 60 * 60,
};
app.addHook("onSend", async (request, reply, payload) => {
  reply.header("X-Content-Type-Options", "nosniff");
  reply.header("X-Frame-Options", "DENY");
  reply.header("Referrer-Policy", "no-referrer");
  reply.header("Permissions-Policy", "camera=(), microphone=(), geolocation=()");
  reply.header("Cross-Origin-Opener-Policy", "same-origin");
  reply.header("Cross-Origin-Resource-Policy", "same-origin");
  reply.header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
  return payload;
});
const allowedOrigins = process.env.CORS_ORIGIN?.split(",").map((value) => value.trim()).filter(Boolean);
await app.register(cors, {
  origin: allowedOrigins?.length ? allowedOrigins : process.env.NODE_ENV === "production" ? false : true,
  credentials: true,
  exposedHeaders: ["Retry-After"],
});
await app.register(cookie);
await app.register(multipart, { limits: { fileSize: 19 * 1024 * 1024 } });
await app.register(rateLimit, { max: 300, timeWindow: "1 minute" });
await app.register(jwt, { secret: config.jwtSecret });

app.addContentTypeParser("application/octet-stream", { parseAs: "buffer" }, (request, body, done) => {
  done(null, body);
});

function bufferToReadableStream(buffer: Buffer): ReadableStream<Uint8Array> {
  return new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(buffer));
      controller.close();
    },
  });
}

app.setErrorHandler((error: any, request, reply) => {
  request.log.warn({ errorCode: typeof error.code === "string" ? error.code : "request_error" }, "Request failed");
  const status = Number(error.statusCode ?? 500);
  if (status >= 500) {
    return reply.code(500).send({ error: { code: "internal_error", message: "Request could not be completed" } });
  }
  return reply.code(status).send({
    error: {
      code: typeof error.code === "string" ? error.code : "request_error",
      message: typeof error.message === "string" ? error.message : "Request was rejected",
    },
  });
});

app.addHook("onRequest", async (request, reply) => {
  const contentType = request.headers["content-type"] ?? "";
  if (["POST", "PUT", "PATCH"].includes(request.method) && contentType && !contentType.includes("application/json") &&
      !contentType.includes("application/octet-stream") && !contentType.includes("multipart/form-data")) {
    return reply.code(415).send({ error: { code: "unsupported_media_type", message: "Unsupported request media type" } });
  }
  if (request.method === "POST" || request.method === "PUT" || request.method === "PATCH") {
    const length = Number(request.headers["content-length"] ?? 0);
    if (length > 20 * 1024 * 1024) {
      return reply.code(413).send({ error: { code: "payload_too_large", message: "Payload exceeds 20 MiB" } });
    }
    skipEmptyJsonBodyParsing(request);
  }
});

const telegram = new TelegramBotAdapter();

declare module "@fastify/jwt" {
  interface FastifyJWT { payload: { sub: string }; user: { sub: string }; }
}

app.decorate("authenticate", async (request: any, reply: any) => {
  try { await request.jwtVerify(); } catch { return reply.code(401).send({ error: { code: "unauthorized", message: "Authentication required" } }); }
});

app.get("/health", async () => ({ ok: true }));

app.post("/api/v1/auth/register", async (request, reply) => {
  const validation = validateRegistrationRequest(request.body);
  if (!validation.value) {
    return reply.code(400).send({
      error: {
        code: "invalid_request",
        message: "Registration request has invalid or missing fields",
        fields: validation.errors,
      },
    });
  }
  const body = validation.value;
  const login = await hashPassword(body.login_password);
  const recovery = await pool.query(
    `INSERT INTO users (
      login_email,login_password_verifier,login_password_salt,login_password_kdf_params,
      mk_password_wrap,mk_password_wrap_salt,mk_password_wrap_kdf_params,
      mk_recovery_wrap,mk_recovery_wrap_salt,mk_recovery_wrap_kdf_params,recovery_key_id
    ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
    ON CONFLICT (login_email) DO NOTHING RETURNING id`,
    [body.login_email, login.verifier, login.salt, login.params,
      Buffer.from(body.mk_password_wrap, "base64"), Buffer.from(body.mk_password_wrap_salt, "base64"), body.mk_password_wrap_kdf_params,
      Buffer.from(body.mk_recovery_wrap, "base64"), Buffer.from(body.mk_recovery_wrap_salt, "base64"), body.mk_recovery_wrap_kdf_params,
      body.recovery_key_id],
  );
  if (!recovery.rowCount) return reply.code(409).send({ error: { code: "email_exists", message: "Account already exists" } });
  return reply.code(201).send({ user_id: recovery.rows[0].id });
});

app.post("/api/v1/auth/login", async (request, reply) => {
  const body = request.body as any;
  if (typeof body?.login_email !== "string" || !body.login_email.trim() ||
      typeof body?.login_password !== "string") {
    return reply.code(400).send({ error: { code: "invalid_request", message: "login_email and login_password required" } });
  }
  const result = await pool.query("SELECT * FROM users WHERE login_email=$1", [body.login_email.trim().toLowerCase()]);
  if (!result.rowCount) {
    return reply.code(401).send({ error: { code: "invalid_credentials", message: "Invalid credentials" } });
  }
  const user = result.rows[0];
  let passwordValid: boolean;
  try {
    passwordValid = await verifyPassword(body.login_password, user.login_password_verifier);
  } catch (error) {
    if (!(error instanceof PasswordHashUnavailableError)) throw error;
    request.log.error({ err: error }, "Password hash cannot be verified in this runtime");
    return reply.code(503).send({
      error: { code: "password_hash_unavailable", message: "Authentication is temporarily unavailable" },
    });
  }
  if (!passwordValid) {
    return reply.code(401).send({ error: { code: "invalid_credentials", message: "Invalid credentials" } });
  }
  if (user.totp_enabled) {
    const totpValid = body.totp && verifyTotp(decryptTotpSecret(user.totp_secret_ciphertext, process.env.TOTP_MASTER_KEY ?? ""), body.totp);
    let backupValid = false;
    if (!totpValid && typeof body.backup_code === "string") {
      const backup = await pool.query(
        "SELECT id FROM totp_backup_codes WHERE user_id=$1 AND code_hash=$2 AND used_at IS NULL",
        [user.id, sha256(body.backup_code)]);
      if (backup.rowCount) {
        backupValid = true;
        await pool.query("UPDATE totp_backup_codes SET used_at=now() WHERE id=$1", [backup.rows[0].id]);
      }
    }
    if (!totpValid && !backupValid) {
      return reply.code(401).send({ error: { code: "totp_required", message: "Valid TOTP or unused backup code required" } });
    }
  }
  if (await passwordHashNeedsRehash(user.login_password_verifier)) {
    const updated = await hashPassword(body.login_password);
    await pool.query(
      `UPDATE users SET login_password_verifier=$1,login_password_salt=$2,
          login_password_kdf_params=$3,updated_at=now()
        WHERE id=$4 AND login_password_verifier=$5`,
      [updated.verifier, updated.salt, updated.params, user.id, user.login_password_verifier],
    );
  }
  const access = app.jwt.sign({ sub: user.id }, { expiresIn: "15m" });
  const family = await pool.query("INSERT INTO refresh_token_families(user_id) VALUES($1) RETURNING id", [user.id]);
  const refresh = crypto.randomBytes(48).toString("base64url");
  await pool.query("INSERT INTO refresh_tokens(family_id,token_hash,expires_at) VALUES($1,$2,now()+interval '30 days')",
    [family.rows[0].id, sha256(refresh)]);
  reply.setCookie("refresh_token", refresh, refreshCookieOptions);
  const telegramLink = await pool.query("SELECT state FROM telegram_links WHERE user_id=$1", [user.id]);
  const response: Record<string, unknown> = {
    access_token: access,
    expires_in: 900,
    user: { id: user.id, email: user.login_email },
    telegram_linked: telegramLink.rows[0]?.state === "linked",
    key_record: {
      mk_password_wrap: user.mk_password_wrap?.toString("base64"),
      mk_password_wrap_salt: user.mk_password_wrap_salt?.toString("base64"),
      mk_password_wrap_kdf_params: user.mk_password_wrap_kdf_params,
      mk_recovery_wrap: user.mk_recovery_wrap?.toString("base64"),
      mk_recovery_wrap_salt: user.mk_recovery_wrap_salt?.toString("base64"),
      mk_recovery_wrap_kdf_params: user.mk_recovery_wrap_kdf_params,
      recovery_key_id: user.recovery_key_id,
    },
  };
  if (request.headers["x-televault-session"] === "secure-storage") response.refresh_token = refresh;
  return response;
});

app.post("/api/v1/auth/totp/setup", { preHandler: (app as any).authenticate }, async (request: any) => {
  const secret = totpSecret();
  await pool.query("UPDATE users SET totp_secret_ciphertext=$1 WHERE id=$2", [encryptTotpSecret(secret, process.env.TOTP_MASTER_KEY ?? ""), request.user.sub]);
  const codes = Array.from({ length: 10 }, () => crypto.randomBytes(5).toString("base64url"));
  await pool.query("DELETE FROM totp_backup_codes WHERE user_id=$1", [request.user.sub]);
  for (const code of codes) {
    await pool.query("INSERT INTO totp_backup_codes(user_id,code_hash) VALUES($1,$2)", [request.user.sub, sha256(code)]);
  }
  return { secret, backup_codes: codes };
});

app.post("/api/v1/auth/totp/enable", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  const result = await pool.query("SELECT totp_secret_ciphertext FROM users WHERE id=$1", [request.user.sub]);
  if (!result.rowCount || !verifyTotp(decryptTotpSecret(result.rows[0].totp_secret_ciphertext, process.env.TOTP_MASTER_KEY ?? ""), body?.totp ?? "")) {
    return reply.code(400).send({ error: { code: "totp_invalid", message: "Invalid TOTP" } });
  }
  await pool.query("UPDATE users SET totp_enabled=true WHERE id=$1", [request.user.sub]);
  return { enabled: true };
});

app.post("/api/v1/auth/logout", async (request, reply) => {
  const bodyRefresh = (request.body as any)?.refresh_token;
  const refresh = typeof bodyRefresh === "string" ? bodyRefresh : (request as any).cookies?.refresh_token;
  if (refresh) await pool.query("UPDATE refresh_tokens SET revoked_at=now() WHERE token_hash=$1", [sha256(refresh)]);
  reply.clearCookie("refresh_token", { path: "/api/v1/auth" });
  return { ok: true };
});

app.post("/api/v1/auth/refresh", async (request, reply) => {
  const bodyRefresh = (request.body as any)?.refresh_token;
  const refresh = typeof bodyRefresh === "string" ? bodyRefresh : (request as any).cookies?.refresh_token;
  if (!refresh) {
    reply.clearCookie("refresh_token", { path: "/api/v1/auth" });
    return reply.code(401).send({ error: { code: "refresh_required", message: "Refresh session required" } });
  }
  const current = await pool.query(
    `SELECT t.id,t.family_id,t.expires_at,t.revoked_at,t.replaced_by,f.user_id,f.revoked_at AS family_revoked
       FROM refresh_tokens t JOIN refresh_token_families f ON f.id=t.family_id
      WHERE t.token_hash=$1`,
    [sha256(refresh)]);
  if (!current.rowCount) {
    reply.clearCookie("refresh_token", { path: "/api/v1/auth" });
    return reply.code(401).send({ error: { code: "invalid_refresh", message: "Invalid refresh token" } });
  }
  const token = current.rows[0];
  if (token.revoked_at || token.family_revoked || token.replaced_by || new Date(token.expires_at) <= new Date()) {
    await pool.query("UPDATE refresh_token_families SET revoked_at=now() WHERE id=$1", [token.family_id]);
    reply.clearCookie("refresh_token", { path: "/api/v1/auth" });
    return reply.code(401).send({ error: { code: "refresh_reuse", message: "Refresh token reuse detected; session revoked" } });
  }
  const next = crypto.randomBytes(48).toString("base64url");
  const inserted = await pool.query(
    "INSERT INTO refresh_tokens(family_id,token_hash,expires_at) VALUES($1,$2,now()+interval '30 days') RETURNING id",
    [token.family_id, sha256(next)]);
  await pool.query("UPDATE refresh_tokens SET revoked_at=now(),replaced_by=$1 WHERE id=$2", [inserted.rows[0].id, token.id]);
  const access = app.jwt.sign({ sub: token.user_id }, { expiresIn: "15m" });
  reply.setCookie("refresh_token", next, refreshCookieOptions);
  const userResult = await pool.query(
    `SELECT id,login_email,mk_password_wrap,mk_password_wrap_salt,mk_password_wrap_kdf_params,
            mk_recovery_wrap,mk_recovery_wrap_salt,mk_recovery_wrap_kdf_params,recovery_key_id
       FROM users WHERE id=$1`,
    [token.user_id]);
  if (!userResult.rowCount) {
    await pool.query("UPDATE refresh_token_families SET revoked_at=now() WHERE id=$1", [token.family_id]);
    reply.clearCookie("refresh_token", { path: "/api/v1/auth" });
    return reply.code(401).send({ error: { code: "user_unavailable", message: "Session account is unavailable" } });
  }
  const user = userResult.rows[0];
  const telegramLink = await pool.query("SELECT state FROM telegram_links WHERE user_id=$1", [user.id]);
  const response: Record<string, unknown> = {
    access_token: access,
    expires_in: 900,
    user: { id: user.id, email: user.login_email },
    telegram_linked: telegramLink.rows[0]?.state === "linked",
    key_record: {
      mk_password_wrap: user.mk_password_wrap?.toString("base64"),
      mk_password_wrap_salt: user.mk_password_wrap_salt?.toString("base64"),
      mk_password_wrap_kdf_params: user.mk_password_wrap_kdf_params,
      mk_recovery_wrap: user.mk_recovery_wrap?.toString("base64"),
      mk_recovery_wrap_salt: user.mk_recovery_wrap_salt?.toString("base64"),
      mk_recovery_wrap_kdf_params: user.mk_recovery_wrap_kdf_params,
      recovery_key_id: user.recovery_key_id,
    },
  };
  if (request.headers["x-televault-session"] === "secure-storage") response.refresh_token = next;
  return response;
});

app.post("/api/v1/auth/sessions/revoke", { preHandler: (app as any).authenticate }, async (request: any) => {
  await pool.query(
    `UPDATE refresh_token_families SET revoked_at=now()
      WHERE user_id=$1 AND revoked_at IS NULL`,
    [request.user.sub]);
  return { revoked: true };
});

app.post("/api/v1/auth/encryption-password/change", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.mk_password_wrap || !body?.mk_password_wrap_salt || !body?.mk_password_wrap_kdf_params) {
    return reply.code(400).send({ error: { code: "invalid_request", message: "New MK password wrap, salt, and KDF parameters required" } });
  }
  try {
    Buffer.from(body.mk_password_wrap, "base64");
    Buffer.from(body.mk_password_wrap_salt, "base64");
  } catch {
    return reply.code(400).send({ error: { code: "invalid_base64", message: "Wrap fields must be base64" } });
  }
  await pool.query(
    `UPDATE users SET mk_password_wrap=$1,mk_password_wrap_salt=$2,mk_password_wrap_kdf_params=$3,updated_at=now()
     WHERE id=$4`,
    [Buffer.from(body.mk_password_wrap, "base64"), Buffer.from(body.mk_password_wrap_salt, "base64"), body.mk_password_wrap_kdf_params, request.user.sub]);
  return { changed: true, reupload_required: false };
});

app.post("/api/v1/telegram/webhook", async (request, reply) => {
  if (request.headers["x-telegram-bot-api-secret-token"] !== config.telegramWebhookSecret) {
    return reply.code(401).send({ error: { code: "invalid_webhook_secret", message: "Invalid webhook secret" } });
  }
  const update = request.body as any;
  const safeReply = async (chatId: number, text: string) => {
    try {
      await telegram.sendMessage(chatId, text);
    } catch (error) {
      request.log.warn({ err: error instanceof Error ? error.message : "telegram_reply_failed" }, "Telegram reply failed");
    }
  };
  const membership = update?.my_chat_member;
  if (membership?.new_chat_member?.status === "kicked" || membership?.new_chat_member?.status === "left") {
    await pool.query("UPDATE telegram_links SET state='revoked',revoked_at=now() WHERE chat_id=$1", [membership.chat.id]);
    return { ok: true };
  }
  const message = update?.message;
  const command = message?.text?.trim();
  if (command === "/status" || command === "/last") {
    const link = await pool.query("SELECT user_id FROM telegram_links WHERE chat_id=$1 AND state='linked'", [message.chat.id]);
    if (!link.rowCount) {
      await telegram.apiCall("sendMessage", { chat_id: message.chat.id, text: "No linked TeleVault account." });
      return { ok: true };
    }
    const userId = link.rows[0].user_id;
    if (command === "/status") {
      const counts = await pool.query(
        `SELECT
           (SELECT count(*) FROM files WHERE user_id=$1 AND trash_at IS NULL) AS files,
           (SELECT count(*) FROM files WHERE user_id=$1 AND trash_at IS NOT NULL) AS trash,
           (SELECT count(*) FROM file_versions v JOIN files f ON f.id=v.file_id
              WHERE f.user_id=$1 AND v.state='uploading') AS active_uploads`,
        [userId]);
      await telegram.apiCall("sendMessage", {
        chat_id: message.chat.id,
        text: `TeleVault status: ${counts.rows[0].files} active files, ${counts.rows[0].trash} trashed files, ${counts.rows[0].active_uploads} active uploads.`,
      });
    } else {
      const last = await pool.query(
        "SELECT created_at FROM files WHERE user_id=$1 ORDER BY created_at DESC LIMIT 1",
        [userId]);
      const timestamp = last.rowCount ? new Date(last.rows[0].created_at).toISOString() : "none";
      await telegram.apiCall("sendMessage", { chat_id: message.chat.id, text: `Last TeleVault file timestamp: ${timestamp}` });
    }
    return { ok: true };
  }
  const startMatch = message?.text?.match(/^\/start(?:\s+(.+))?/i);
  if (startMatch && !startMatch[1]) {
    await safeReply(message.chat.id, "Send TeleVault a deep link containing a current link code. Open the link from your TeleVault account settings to connect this chat.");
    return { ok: true };
  }
  if (!startMatch) return { ok: true };
  const code = startMatch[1];
  const codeResult = await pool.query(
    "UPDATE telegram_link_codes SET consumed_at=now() WHERE code_hash=$1 AND consumed_at IS NULL AND expires_at>now() RETURNING user_id",
    [sha256(code)]);
  if (!codeResult.rowCount) {
    await safeReply(message.chat.id, "This TeleVault link code is invalid or expired. Create a new code from TeleVault and try again.");
    return { ok: true };
  }
  await pool.query("DELETE FROM telegram_links WHERE chat_id=$1 AND user_id<>$2", [message.chat.id, codeResult.rows[0].user_id]);
  await pool.query(`INSERT INTO telegram_links(user_id,chat_id,state,linked_at)
    VALUES($1,$2,'linked',now())
    ON CONFLICT (user_id) DO UPDATE SET chat_id=EXCLUDED.chat_id,state='linked',linked_at=now(),revoked_at=NULL`,
    [codeResult.rows[0].user_id, message.chat.id]);
  await safeReply(message.chat.id, "TeleVault linked successfully. Next: return to the app, confirm the chat status, then start an encrypted upload.");
  return { ok: true };
});

app.post("/api/v1/telegram/link/start", { preHandler: (app as any).authenticate }, async (request: any) => {
  const code = crypto.randomBytes(24).toString("base64url");
  const inserted = await pool.query(
    "INSERT INTO telegram_link_codes(code_hash,user_id,expires_at) VALUES($1,$2,now()+interval '10 minutes') RETURNING expires_at",
    [sha256(code), request.user.sub]);
  return {
    deep_link: `https://t.me/${process.env.TELEGRAM_BOT_USERNAME}?start=${code}`,
    expires_at: inserted.rows[0].expires_at,
    expires_in: 600,
  };
});

app.post("/api/v1/index-snapshots", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.kind || !["manual", "periodic", "recovery"].includes(body.kind) ||
      !Number.isSafeInteger(body.sequence) || !Number.isSafeInteger(body.chunk_count) || body.chunk_count < 1) {
    return reply.code(400).send({ error: { code: "invalid_request", message: "Valid snapshot kind, sequence, and chunk_count required" } });
  }
  const result = await pool.query(
    `INSERT INTO encrypted_index_snapshots(user_id,kind,sequence,chunk_count,pinned)
     VALUES($1,$2,$3,$4,$5) ON CONFLICT(user_id,sequence) DO NOTHING
     RETURNING id,sequence,kind,pinned,created_at`,
    [request.user.sub, body.kind, body.sequence, body.chunk_count, body.pinned === true]);
  if (!result.rowCount) return reply.code(409).send({ error: { code: "snapshot_conflict", message: "Snapshot sequence already exists" } });
  return reply.code(201).send({ snapshot: result.rows[0] });
});

app.put("/api/v1/index-snapshots/:snapshotId/chunks/:chunkIndex", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(request.params.snapshotId)) {
    return reply.code(404).send({ error: { code: "snapshot_not_found", message: "Snapshot not found" } });
  }
  const snapshot = await pool.query(
    "SELECT id,chunk_count FROM encrypted_index_snapshots WHERE id=$1 AND user_id=$2",
    [request.params.snapshotId, request.user.sub]);
  if (!snapshot.rowCount) return reply.code(404).send({ error: { code: "snapshot_not_found", message: "Snapshot not found" } });
  const chunkIndex = Number(request.params.chunkIndex);
  if (!Number.isSafeInteger(chunkIndex) || chunkIndex < 0 || chunkIndex >= snapshot.rows[0].chunk_count) {
    return reply.code(400).send({ error: { code: "invalid_chunk_index", message: "Snapshot chunk index is out of range" } });
  }
  const hashHeader = request.headers["x-televault-ciphertext-sha256"];
  const size = Number(request.headers["content-length"] ?? 0);
  if (!hashHeader || size <= 0 || size > 19 * 1024 * 1024) {
    return reply.code(400).send({ error: { code: "invalid_chunk", message: "Valid ciphertext hash and <=19 MiB size required" } });
  }
  const cipherHash = Buffer.from(String(hashHeader), "base64");
  if (cipherHash.length !== 32) return reply.code(400).send({ error: { code: "invalid_hash", message: "Ciphertext SHA-256 must be 32 bytes" } });

  const link = await pool.query("SELECT chat_id FROM telegram_links WHERE user_id=$1 AND state='linked'", [request.user.sub]);
  if (!link.rowCount) return reply.code(409).send({ error: { code: "telegram_not_linked", message: "Link Telegram first" } });
  const bodyBuffer = Buffer.isBuffer(request.body) ? request.body : Buffer.alloc(0);
  if (bodyBuffer.length !== size) return reply.code(400).send({ error: { code: "invalid_chunk_size", message: "Content-Length does not match received ciphertext" } });
  const stream = bufferToReadableStream(bodyBuffer);
  const [telegramStream, hashStream] = stream.tee();
  const hashPromise = (async () => {
    const hasher = crypto.createHash("sha256");
    for await (const block of Readable.fromWeb(hashStream as any)) hasher.update(block);
    return hasher.digest();
  })();
  const sent = await telegram.sendDocument(Number(link.rows[0].chat_id), telegramStream, `televault-snapshot-${request.params.snapshotId}-${chunkIndex}.bin`);
  const actualHash = await hashPromise;
  if (!actualHash.equals(cipherHash)) return reply.code(422).send({ error: { code: "ciphertext_hash_mismatch", message: "Ciphertext hash mismatch" } });
  const inserted = await pool.query(
    `INSERT INTO encrypted_index_snapshot_chunks(snapshot_id,chunk_index,ciphertext_sha256,ciphertext_size,telegram_message_id,telegram_file_id)
     VALUES($1,$2,$3,$4,$5,$6)
     ON CONFLICT(snapshot_id,chunk_index) DO UPDATE SET ciphertext_sha256=EXCLUDED.ciphertext_sha256,ciphertext_size=EXCLUDED.ciphertext_size,telegram_message_id=EXCLUDED.telegram_message_id,telegram_file_id=EXCLUDED.telegram_file_id
     RETURNING chunk_index`,
    [request.params.snapshotId, chunkIndex, cipherHash, size, sent.messageId, sent.fileId]);
  return { chunk_index: inserted.rows[0].chunk_index, telegram_message_id: sent.messageId, telegram_file_id: sent.fileId };
});

app.get("/api/v1/index-snapshots/:snapshotId/chunks/:chunkIndex", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    `SELECT c.telegram_file_id
       FROM encrypted_index_snapshot_chunks c JOIN encrypted_index_snapshots s ON s.id=c.snapshot_id
      WHERE s.id=$1 AND s.user_id=$2 AND c.chunk_index=$3`,
    [request.params.snapshotId, request.user.sub, Number(request.params.chunkIndex)]);
  if (!result.rowCount || !result.rows[0].telegram_file_id) {
    return reply.code(404).send({ error: { code: "snapshot_chunk_not_found", message: "Snapshot chunk not found" } });
  }
  const stream = await telegram.getFile(result.rows[0].telegram_file_id);
  reply.header("content-type", "application/octet-stream");
  reply.header("cache-control", "no-store");
  return reply.send(Readable.fromWeb(stream as any));
});

app.get("/api/v1/index-snapshots", { preHandler: (app as any).authenticate }, async (request: any) => {
  const result = await pool.query(
    "SELECT id,kind,sequence,chunk_count,pinned,telegram_message_id,telegram_file_id,created_at FROM encrypted_index_snapshots WHERE user_id=$1 ORDER BY sequence DESC",
    [request.user.sub]);
  return { snapshots: result.rows };
});

app.post("/api/v1/index-snapshots/:snapshotId/pin", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.telegram_message_id && body.telegram_message_id !== 0) {
    return reply.code(400).send({ error: { code: "invalid_request", message: "telegram_message_id required" } });
  }
  const result = await pool.query(
    "UPDATE encrypted_index_snapshots SET pinned=true,telegram_message_id=$1,telegram_file_id=$2 WHERE id=$3 AND user_id=$4 RETURNING id,pinned",
    [body.telegram_message_id, body.telegram_file_id ?? null, request.params.snapshotId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "snapshot_not_found", message: "Snapshot not found" } });
  return { pinned: true };
});

app.get("/api/v1/telegram/link/status", { preHandler: (app as any).authenticate }, async (request: any) => {
  const [link, code] = await Promise.all([
    pool.query("SELECT state,chat_id,linked_at,revoked_at FROM telegram_links WHERE user_id=$1", [request.user.sub]),
    pool.query(
      `SELECT expires_at,consumed_at,created_at,(expires_at>now()) AS is_active FROM telegram_link_codes
        WHERE user_id=$1 ORDER BY created_at DESC LIMIT 1`,
      [request.user.sub]),
  ]);
  return resolveTelegramLinkStatus(link.rows[0], code.rows[0]);
});

app.delete("/api/v1/telegram/link", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    "UPDATE telegram_links SET state='revoked',revoked_at=now() WHERE user_id=$1 AND state='linked' RETURNING id",
    [request.user.sub]);
  return result.rowCount ? { unlinked: true } : reply.code(404).send({ error: { code: "telegram_not_linked", message: "Telegram is not linked" } });
});

app.get("/api/v1/status", { preHandler: (app as any).authenticate }, async (request: any) => {
  const result = await pool.query(
    `SELECT
       (SELECT count(*) FROM files WHERE user_id=$1 AND trash_at IS NULL) AS active_files,
       (SELECT count(*) FROM files WHERE user_id=$1 AND trash_at IS NOT NULL) AS trashed_files,
       (SELECT count(*) FROM file_versions v JOIN files f ON f.id=v.file_id
          WHERE f.user_id=$1 AND v.state='uploading') AS active_uploads,
       (SELECT count(*) FROM chunks c JOIN file_versions v ON v.id=c.file_version_id
          JOIN files f ON f.id=v.file_id
          WHERE f.user_id=$1 AND c.upload_state='confirmed') AS confirmed_chunks,
       (SELECT max(created_at) FROM files WHERE user_id=$1) AS last_file_at`,
    [request.user.sub]);
  const link = await pool.query("SELECT state,linked_at FROM telegram_links WHERE user_id=$1", [request.user.sub]);
  return {
    counts: {
      active_files: Number(result.rows[0].active_files),
      trashed_files: Number(result.rows[0].trashed_files),
      active_uploads: Number(result.rows[0].active_uploads),
      confirmed_chunks: Number(result.rows[0].confirmed_chunks),
    },
    dates: { last_file_at: result.rows[0].last_file_at, telegram_linked_at: link.rows[0]?.linked_at ?? null },
    queue: { state: Number(result.rows[0].active_uploads) > 0 ? "active" : "idle" },
  };
});

app.post("/api/v1/shares", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.file_id || !body?.version_id || !body?.expires_at) {
    return reply.code(400).send({ error: { code: "invalid_request", message: "file_id, version_id, and expires_at required" } });
  }
  const owned = await pool.query(
    `SELECT v.id FROM file_versions v JOIN files f ON f.id=v.file_id
      WHERE f.id=$1 AND v.id=$2 AND f.user_id=$3`,
    [body.file_id, body.version_id, request.user.sub]);
  if (!owned.rowCount) return reply.code(404).send({ error: { code: "share_target_not_found", message: "File version not found" } });
  const expires = new Date(body.expires_at);
  if (Number.isNaN(expires.getTime()) || expires <= new Date()) {
    return reply.code(400).send({ error: { code: "invalid_expiry", message: "expires_at must be in the future" } });
  }
  const publicId = crypto.randomBytes(24).toString("base64url");
  const inserted = await pool.query(
    `INSERT INTO shares(user_id,file_id,version_id,public_id,expires_at)
     VALUES($1,$2,$3,$4,$5) RETURNING id,public_id,expires_at`,
    [request.user.sub, body.file_id, body.version_id, publicId, expires]);
  const origin = process.env.PUBLIC_APP_URL ?? "https://televault.invalid";
  return reply.code(201).send({
    share_id: inserted.rows[0].id,
    public_id: inserted.rows[0].public_id,
    expires_at: inserted.rows[0].expires_at,
    url_fragment_template: `${origin}/share/${inserted.rows[0].public_id}#key=<FILE_KEY_ONLY>`,
  });
});

app.post("/api/v1/shares/:shareId/revoke", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    "UPDATE shares SET revoked_at=now() WHERE id=$1 AND user_id=$2 AND revoked_at IS NULL RETURNING id",
    [request.params.shareId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "share_not_found", message: "Share not found" } });
  return { revoked: true };
});

app.get("/api/v1/shares/public/:publicId", async (request: any, reply) => {
  const result = await pool.query(
    `SELECT s.file_id,s.version_id,s.expires_at
       FROM shares s
      WHERE s.public_id=$1 AND s.revoked_at IS NULL AND s.expires_at>now()`,
    [request.params.publicId]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "share_unavailable", message: "Share expired or revoked" } });
  return {
    file_id: result.rows[0].file_id,
    version_id: result.rows[0].version_id,
    expires_at: result.rows[0].expires_at,
  };
});

app.get("/api/v1/shares/public/:publicId/chunks/:chunkIndex", async (request: any, reply) => {
  const share = await pool.query(
    `SELECT file_id,version_id FROM shares
      WHERE public_id=$1 AND revoked_at IS NULL AND expires_at>now()`,
    [request.params.publicId]);
  if (!share.rowCount) return reply.code(404).send({ error: { code: "share_unavailable", message: "Share expired or revoked" } });
  const chunk = await pool.query(
    `SELECT c.telegram_file_id,c.upload_state
       FROM chunks c JOIN file_versions v ON v.id=c.file_version_id
      WHERE v.id=$1 AND v.file_id=$2 AND c.chunk_index=$3`,
    [share.rows[0].version_id, share.rows[0].file_id, Number(request.params.chunkIndex)]);
  if (!chunk.rowCount || chunk.rows[0].upload_state !== "confirmed" || !chunk.rows[0].telegram_file_id) {
    return reply.code(404).send({ error: { code: "chunk_not_found", message: "Confirmed chunk not found" } });
  }
  const stream = await telegram.getFile(chunk.rows[0].telegram_file_id);
  reply.header("content-type", "application/octet-stream");
  reply.header("cache-control", "private, no-store");
  return reply.send(Readable.fromWeb(stream as any));
});

app.get("/api/v1/files", { preHandler: (app as any).authenticate }, async (request: any) => {
  const includeTrash = request.query?.trash === "true";
  const result = await pool.query(
    `SELECT id,random_file_id,encrypted_metadata,folder_id,current_version_id,trash_at,purge_due_at,created_at
       FROM files WHERE user_id=$1 AND ($2 OR trash_at IS NULL) ORDER BY created_at DESC`,
    [request.user.sub, includeTrash]);
  return { files: result.rows };
});

app.post("/api/v1/files", { preHandler: (app as any).authenticate }, async (request: any) => {
  const body = request.body as any;
  if (!body?.random_file_id || !body?.encrypted_metadata) {
    throw { statusCode: 400, code: "invalid_request" };
  }
  if (body.folder_id) {
    const folder = await pool.query("SELECT id FROM folders WHERE id=$1 AND user_id=$2", [body.folder_id, request.user.sub]);
    if (!folder.rowCount) throw { statusCode: 404, code: "folder_not_found" };
  }
  const result = await pool.query(
    "INSERT INTO files(user_id,random_file_id,encrypted_metadata,folder_id) VALUES($1,$2,$3,$4) RETURNING id",
    [request.user.sub, Buffer.from(body.random_file_id, "base64"), Buffer.from(body.encrypted_metadata, "base64"), body.folder_id ?? null]);
  return { file_id: result.rows[0].id };
});

app.patch("/api/v1/files/:fileId/folder", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (body.folder_id) {
    const folder = await pool.query("SELECT id FROM folders WHERE id=$1 AND user_id=$2", [body.folder_id, request.user.sub]);
    if (!folder.rowCount) return reply.code(404).send({ error: { code: "folder_not_found", message: "Folder not found" } });
  }
  const result = await pool.query(
    "UPDATE files SET folder_id=$1,updated_at=now() WHERE id=$2 AND user_id=$3 RETURNING id",
    [body.folder_id ?? null, request.params.fileId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "file_not_found", message: "File not found" } });
  return { updated: true };
});

app.get("/api/v1/folders", { preHandler: (app as any).authenticate }, async (request: any) => {
  const result = await pool.query(
    "SELECT id,parent_folder_id,encrypted_metadata,trash_at,created_at FROM folders WHERE user_id=$1 ORDER BY created_at",
    [request.user.sub]);
  return { folders: result.rows.map((row: any) => ({
    ...row,
    encrypted_metadata: Buffer.isBuffer(row.encrypted_metadata)
      ? row.encrypted_metadata.toString("base64")
      : row.encrypted_metadata,
  })) };
});

app.post("/api/v1/folders", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.encrypted_metadata) return reply.code(400).send({ error: { code: "invalid_request", message: "encrypted_metadata required" } });
  if (body.parent_folder_id) {
    const parent = await pool.query("SELECT id FROM folders WHERE id=$1 AND user_id=$2", [body.parent_folder_id, request.user.sub]);
    if (!parent.rowCount) return reply.code(404).send({ error: { code: "folder_not_found", message: "Parent folder not found" } });
  }
  const result = await pool.query(
    "INSERT INTO folders(user_id,parent_folder_id,encrypted_metadata) VALUES($1,$2,$3) RETURNING id,parent_folder_id,encrypted_metadata,created_at",
    [request.user.sub, body.parent_folder_id ?? null, Buffer.from(body.encrypted_metadata, "base64")]);
  return reply.code(201).send({ folder: result.rows[0] });
});

app.patch("/api/v1/folders/:folderId", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  const { folderId } = request.params;
  if (body.parent_folder_id) {
    const parent = await pool.query("SELECT id FROM folders WHERE id=$1 AND user_id=$2", [body.parent_folder_id, request.user.sub]);
    if (!parent.rowCount) return reply.code(404).send({ error: { code: "folder_not_found", message: "Parent folder not found" } });
  }
  const result = await pool.query(
    `UPDATE folders SET parent_folder_id=COALESCE($1,parent_folder_id),
       encrypted_metadata=COALESCE($2,encrypted_metadata),updated_at=now()
     WHERE id=$3 AND user_id=$4
     RETURNING id,parent_folder_id,encrypted_metadata,updated_at`,
    [body.parent_folder_id ?? null, body.encrypted_metadata ? Buffer.from(body.encrypted_metadata, "base64") : null, folderId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "folder_not_found", message: "Folder not found" } });
  return { folder: result.rows[0] };
});

app.delete("/api/v1/folders/:folderId", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query("DELETE FROM folders WHERE id=$1 AND user_id=$2 RETURNING id", [request.params.folderId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "folder_not_found", message: "Folder not found" } });
  return { deleted: true };
});

app.get("/api/v1/files/:fileId/versions", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    `SELECT v.id,v.version_number,v.chunk_size,v.wire_budget,v.header_format,v.algorithm,v.wrapped_file_key,v.encrypted_metadata,v.state,v.created_at,
            (f.current_version_id=v.id) AS selected
       FROM file_versions v JOIN files f ON f.id=v.file_id
      WHERE f.id=$1 AND f.user_id=$2 ORDER BY v.version_number`,
    [request.params.fileId, request.user.sub]);
  if (!result.rowCount) {
    const owned = await pool.query("SELECT id FROM files WHERE id=$1 AND user_id=$2", [request.params.fileId, request.user.sub]);
    if (!owned.rowCount) return reply.code(404).send({ error: { code: "file_not_found", message: "File not found" } });
  }
  return { versions: result.rows };
});

app.post("/api/v1/files/:fileId/versions/:versionId/select", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    `UPDATE files f SET current_version_id=v.id,updated_at=now()
       FROM file_versions v
      WHERE f.id=$1 AND f.user_id=$2 AND v.id=$3 AND v.file_id=f.id
      RETURNING f.id`,
    [request.params.fileId, request.user.sub, request.params.versionId]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "version_not_found", message: "Version not found" } });
  return { selected_version_id: request.params.versionId };
});

app.post("/api/v1/files/:fileId/trash", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    "UPDATE files SET trash_at=COALESCE(trash_at,now()),purge_due_at=COALESCE(purge_due_at,now()+interval '30 days'),updated_at=now() WHERE id=$1 AND user_id=$2 RETURNING id,purge_due_at",
    [request.params.fileId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "file_not_found", message: "File not found" } });
  return { trash_at: new Date().toISOString(), purge_due_at: result.rows[0].purge_due_at };
});

app.post("/api/v1/files/:fileId/restore", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const result = await pool.query(
    "UPDATE files SET trash_at=NULL,purge_due_at=NULL,updated_at=now() WHERE id=$1 AND user_id=$2 RETURNING id",
    [request.params.fileId, request.user.sub]);
  if (!result.rowCount) return reply.code(404).send({ error: { code: "file_not_found", message: "File not found" } });
  return { restored: true };
});

app.post("/api/v1/trash/purge-due", { preHandler: (app as any).authenticate }, async (request: any) => {
  const result = await pool.query(
    "DELETE FROM files WHERE user_id=$1 AND purge_due_at IS NOT NULL AND purge_due_at<=now() RETURNING id",
    [request.user.sub]);
  return { purged_file_ids: result.rows.map((row: any) => row.id), telegram_ciphertext_not_guaranteed_deleted: true };
});

app.put("/api/v1/dedup", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const body = request.body as any;
  if (!body?.hmac_sha256 || !body?.file_version_id) return reply.code(400).send({ error: { code: "invalid_request", message: "hmac_sha256 and file_version_id required" } });
  const hmac = Buffer.from(body.hmac_sha256, "base64");
  if (hmac.length !== 32) return reply.code(400).send({ error: { code: "invalid_dedup_tag", message: "HMAC-SHA256 tag must be 32 bytes" } });
  const owned = await pool.query(
    "SELECT v.id FROM file_versions v JOIN files f ON f.id=v.file_id WHERE v.id=$1 AND f.user_id=$2",
    [body.file_version_id, request.user.sub]);
  if (!owned.rowCount) return reply.code(404).send({ error: { code: "version_not_found", message: "Version not found" } });
  const inserted = await pool.query(
    `INSERT INTO file_dedup(user_id,hmac_sha256,file_version_id) VALUES($1,$2,$3)
     ON CONFLICT(user_id,hmac_sha256) DO NOTHING RETURNING id`,
    [request.user.sub, hmac, body.file_version_id]);
  return { stored: Boolean(inserted.rowCount), duplicate: !inserted.rowCount };
});

app.post("/api/v1/files/:fileId/versions", { preHandler: (app as any).authenticate }, async (request: any) => {
  const body = request.body as any;
  const { fileId } = request.params;
  const owned = await pool.query("SELECT id FROM files WHERE id=$1 AND user_id=$2", [fileId, request.user.sub]);
  if (!owned.rowCount) return { statusCode: 404 };
  if (!body?.random_version_id || !Number.isInteger(body?.chunk_size) || !Number.isInteger(body?.wire_budget) ||
      !body?.header_format || !body?.algorithm || !body?.wrapped_file_key || !body?.encrypted_metadata) {
    throw { statusCode: 400, code: "invalid_request" };
  }
  const result = await pool.query(
    `INSERT INTO file_versions(
       file_id,random_version_id,version_number,chunk_size,wire_budget,header_format,algorithm,
       wrapped_file_key,encrypted_metadata,state
     ) VALUES($1,$2,COALESCE((SELECT max(version_number)+1 FROM file_versions WHERE file_id=$1),1),
       $3,$4,$5,$6,$7,$8,'uploading') RETURNING id,version_number`,
    [fileId, Buffer.from(body.random_version_id, "base64"), body.chunk_size, body.wire_budget,
      body.header_format, body.algorithm, Buffer.from(body.wrapped_file_key, "base64"),
      Buffer.from(body.encrypted_metadata, "base64")]);
  await pool.query(
    "UPDATE files SET current_version_id=COALESCE(current_version_id,$1),updated_at=now() WHERE id=$2",
    [result.rows[0].id, fileId]);
  return { version_id: result.rows[0].id, version_number: Number(result.rows[0].version_number) };
});

app.get("/api/v1/files/:fileId/versions/:versionId/chunks/:chunkIndex", { preHandler: (app as any).authenticate }, async (request: any, reply) => {
  const { fileId, versionId, chunkIndex } = request.params;
  const result = await pool.query(
    `SELECT c.telegram_file_id,c.upload_state
       FROM chunks c JOIN file_versions v ON v.id=c.file_version_id
       JOIN files f ON f.id=v.file_id
      WHERE f.id=$1 AND v.id=$2 AND c.chunk_index=$3 AND f.user_id=$4`,
    [fileId, versionId, Number(chunkIndex), request.user.sub]);
  if (!result.rowCount || result.rows[0].upload_state !== "confirmed" || !result.rows[0].telegram_file_id) {
    return reply.code(404).send({ error: { code: "chunk_not_found", message: "Confirmed chunk not found" } });
  }
  const stream = await telegram.getFile(result.rows[0].telegram_file_id);
  reply.header("content-type", "application/octet-stream");
  reply.header("cache-control", "no-store");
  return reply.send(Readable.fromWeb(stream as any));
});

app.get("/api/v1/files/:fileId/versions/:versionId/resume", { preHandler: (app as any).authenticate }, async (request: any) => {
  const { fileId, versionId } = request.params;
  const chunks = await pool.query(
    `SELECT c.chunk_index,c.upload_state,c.ciphertext_hash
       FROM chunks c JOIN file_versions v ON v.id=c.file_version_id
       JOIN files f ON f.id=v.file_id
      WHERE f.id=$1 AND v.id=$2 AND f.user_id=$3 ORDER BY c.chunk_index`,
    [fileId, versionId, request.user.sub]);
  const confirmed = chunks.rows.filter((c: any) => c.upload_state === "confirmed").map((c: any) => Number(c.chunk_index));
  const confirmedSet = new Set(confirmed);
  const recorded = chunks.rows.map((c: any) => Number(c.chunk_index));
  const maxIndex = recorded.length ? Math.max(...recorded) : -1;
  const missing: number[] = [];
  for (let i = 0; i <= maxIndex; i++) if (!confirmedSet.has(i)) missing.push(i);
  const next = missing.length ? missing[0] : (confirmed.length ? Math.max(...confirmed) + 1 : 0);
  return {
    next_chunk_index: next,
    confirmed_indices: confirmed,
    missing_indices: missing,
    conflicts: [],
    upload_state: missing.length ? "paused" : "resumable",
  };
});

app.put("/api/v1/files/:fileId/versions/:versionId/chunks/:chunkIndex", {
  preHandler: (app as any).authenticate,
}, async (request: any, reply) => {
  const { fileId, versionId, chunkIndex } = request.params;
  const idem = request.headers["idempotency-key"];
  const chunkIdHeader = request.headers["x-televault-chunk-id"];
  const hashHeader = request.headers["x-televault-ciphertext-sha256"];
  if (!idem || !chunkIdHeader || !hashHeader || !/^[0-9a-f-]{36}$/i.test(String(idem))) {
    return reply.code(400).send({ error: { code: "missing_idempotency", message: "Idempotency-Key, chunk ID, and ciphertext hash are required" } });
  }
  const ownership = await pool.query(
    `SELECT v.id FROM file_versions v JOIN files f ON f.id=v.file_id
     WHERE v.id=$1 AND f.id=$2 AND f.user_id=$3`,
    [versionId, fileId, request.user.sub]);
  if (!ownership.rowCount) return reply.code(404).send({ error: { code: "not_found", message: "Version not found" } });

  const bodyBuffer = Buffer.isBuffer(request.body) ? request.body : Buffer.alloc(0);
  const size = bodyBuffer.length;
  const declaredSize = request.headers["content-length"];
  if (declaredSize && Number(declaredSize) !== size) {
    return reply.code(400).send({ error: { code: "invalid_chunk_size", message: "Content-Length does not match received ciphertext" } });
  }
  const actualHash = crypto.createHash("sha256").update(bodyBuffer).digest();
  if (!actualHash.equals(Buffer.from(String(hashHeader), "base64"))) {
    return reply.code(422).send({ error: { code: "ciphertext_hash_mismatch", message: "Ciphertext hash mismatch" } });
  }
  const chunkId = Buffer.from(String(chunkIdHeader), "base64url");
  const cipherHash = Buffer.from(String(hashHeader), "base64");
  const chunkIdConflict = await pool.query(
    `SELECT chunk_index FROM chunks
      WHERE file_version_id=$1 AND random_chunk_id=$2 AND chunk_index<>$3`,
    [versionId, chunkId, Number(chunkIndex)]);
  if (chunkIdConflict.rowCount) {
    return reply.code(409).send({ error: { code: "chunk_conflict", message: "Chunk ID is already assigned to another index" } });
  }
  const operationChunkIdConflict = await pool.query(
    `SELECT chunk_index FROM chunk_operations
      WHERE file_version_id=$1 AND random_chunk_id=$2 AND chunk_index<>$3`,
    [versionId, chunkId, Number(chunkIndex)]);
  if (operationChunkIdConflict.rowCount) {
    return reply.code(409).send({ error: { code: "chunk_conflict", message: "Chunk ID is already used by another operation" } });
  }
  const prior = await pool.query(
    `SELECT o.*, c.telegram_file_id,c.telegram_message_id,c.upload_state
       FROM chunk_operations o LEFT JOIN chunks c ON c.id=o.chunk_id
      WHERE o.file_version_id=$1 AND o.chunk_index=$2`,
    [versionId, Number(chunkIndex)]);
  let operationId: string | undefined;
  for (const row of prior.rows) {
    if (String(row.idempotency_key) === String(idem) &&
        row.random_chunk_id.equals(chunkId) &&
        row.ciphertext_hash.equals(cipherHash) &&
        Number(row.ciphertext_size) === size) {
      if (row.upload_state === "confirmed" && row.telegram_file_id) {
        return {
          chunk_index: Number(chunkIndex),
          confirmed: true,
          telegram_file_id: row.telegram_file_id,
          telegram_message_id: row.telegram_message_id,
        };
      }
      operationId = row.id;
      break;
    }
  }
  if (prior.rowCount && !operationId) {
    return reply.code(409).send({ error: { code: "chunk_conflict", message: "Chunk index or chunk ID conflicts with an existing operation" } });
  }

  const link = await pool.query("SELECT chat_id FROM telegram_links WHERE user_id=$1 AND state='linked'", [request.user.sub]);
  if (!link.rowCount) return reply.code(409).send({ error: { code: "telegram_not_linked", message: "Link Telegram first" } });

  if (!operationId) {
    const operation = await pool.query(
      `INSERT INTO chunk_operations(file_version_id,chunk_index,idempotency_key,random_chunk_id,ciphertext_hash,ciphertext_size)
       VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING RETURNING id`,
      [versionId, Number(chunkIndex), idem, chunkId, cipherHash, size]);
    if (!operation.rowCount) {
      return reply.code(409).send({ error: { code: "chunk_conflict", message: "Idempotency operation conflicts" } });
    }
    operationId = operation.rows[0].id;
  }

  const sent = await telegram.sendDocument(
    Number(link.rows[0].chat_id),
    bufferToReadableStream(bodyBuffer),
    `televault-${fileId}-${versionId}-${chunkIndex}.bin`,
  );

  const chunk = await pool.query(
    `INSERT INTO chunks(file_version_id,chunk_index,random_chunk_id,is_last_chunk,ciphertext_hash,ciphertext_size,telegram_file_id,telegram_message_id,upload_state,confirmed_at)
     VALUES($1,$2,$3,$4,$5,$6,$7,$8,'confirmed',now()) ON CONFLICT(file_version_id,chunk_index) DO NOTHING RETURNING id`,
    [versionId, Number(chunkIndex), chunkId, request.headers["x-televault-is-last"] === "true", cipherHash, size, sent.fileId, sent.messageId]);
  if (!chunk.rowCount) return reply.code(409).send({ error: { code: "chunk_conflict", message: "Chunk index was concurrently confirmed" } });
  await pool.query("UPDATE chunk_operations SET chunk_id=$1 WHERE id=$2", [chunk.rows[0].id, operationId]);
  if (request.headers["x-televault-is-last"] === "true") {
    await pool.query("UPDATE file_versions SET state='ready' WHERE id=$1", [versionId]);
  }
  return reply.code(200).send({
    chunk_index: Number(chunkIndex),
    confirmed: true,
    telegram_file_id: sent.fileId,
    telegram_message_id: sent.messageId,
    telegram_retry_count: sent.retryCount,
  });
});

app.addHook("onClose", async () => pool.end());

await app.listen({ port: config.port, host: "0.0.0.0" });
