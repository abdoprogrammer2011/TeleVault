import crypto from "node:crypto";
import fs from "node:fs";

const baseUrl = process.env.TEST_BACKEND_URL ?? "http://127.0.0.1:3000";

function loadEnv(name) {
  const text = fs.existsSync(".env") ? fs.readFileSync(".env", "utf8") : "";
  const line = text.split(/\r?\n/).find((row) => row.startsWith(`${name}=`));
  return line ? line.slice(name.length + 1) : process.env[name];
}

async function request(path, options = {}) {
  const response = await fetch(`${baseUrl}${path}`, options);
  const text = await response.text();
  let body = {};
  try { body = text ? JSON.parse(text) : {}; } catch { body = { text }; }
  return { status: response.status, body, headers: response.headers };
}

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function register(email, suffix) {
  const passwordWrap = crypto.randomBytes(60);
  const recoveryWrap = crypto.randomBytes(60);
  const response = await request("/api/v1/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      login_email: email,
      login_password: `Integration-Password-${suffix}-2026!`,
      mk_password_wrap: passwordWrap.toString("base64"),
      mk_password_wrap_salt: crypto.randomBytes(16).toString("base64"),
      mk_password_wrap_kdf_params: { format: 1 },
      mk_recovery_wrap: recoveryWrap.toString("base64"),
      mk_recovery_wrap_salt: crypto.randomBytes(16).toString("base64"),
      mk_recovery_wrap_kdf_params: { format: 1 },
      recovery_key_id: crypto.randomUUID(),
    }),
  });
  if (response.status !== 201 && response.status !== 409) throw new Error(`register failed ${response.status}`);
  const login = await request("/api/v1/auth/login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ login_email: email, login_password: `Integration-Password-${suffix}-2026!` }),
  });
  assert(login.status === 200, `login failed ${login.status}`);
  return login.body.access_token;
}

async function main() {
  const secret = loadEnv("TELEGRAM_WEBHOOK_SECRET");
  assert(secret, "TELEGRAM_WEBHOOK_SECRET is unavailable");

  const badSecret = await request("/api/v1/telegram/webhook", {
    method: "POST",
    headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": "definitely-invalid" },
    body: JSON.stringify({ message: { text: "/start", chat: { id: 1 } } }),
  });
  assert(badSecret.status === 401, `bad webhook secret expected 401, got ${badSecret.status}`);

  const suffix = crypto.randomBytes(6).toString("hex");
  const emailA = `televault-a-${suffix}@example.com`;
  const emailB = `televault-b-${suffix}@example.com`;
  const tokenA = await register(emailA, suffix);
  const tokenB = await register(emailB, suffix);

  const linkStart = await request("/api/v1/telegram/link/start", {
    method: "POST",
    headers: { authorization: `Bearer ${tokenA}` },
  });
  assert(linkStart.status === 200, `link/start failed ${linkStart.status}: ${JSON.stringify(linkStart.body)}`);
  const code = new URL(linkStart.body.deep_link).searchParams.get("start");
  assert(code, "link code missing");

  const startUpdate = await request("/api/v1/telegram/webhook", {
    method: "POST",
    headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": secret },
    body: JSON.stringify({ message: { text: `/start ${code}`, chat: { id: 987654321 } } }),
  });
  assert(startUpdate.status === 200, `valid start webhook failed ${startUpdate.status}`);

  const plainStart = await request("/api/v1/telegram/webhook", {
    method: "POST",
    headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": secret },
    body: JSON.stringify({ message: { text: "/start", chat: { id: 987654322 } } }),
  });
  assert(plainStart.status === 200, "plain /start should return 200");

  const invalidStart = await request("/api/v1/telegram/webhook", {
    method: "POST",
    headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": secret },
    body: JSON.stringify({ message: { text: "/start invalid-code", chat: { id: 987654323 } } }),
  });
  assert(invalidStart.status === 200, "invalid /start should return 200");

  const kick = await request("/api/v1/telegram/webhook", {
    method: "POST",
    headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": secret },
    body: JSON.stringify({ my_chat_member: { chat: { id: 987654321 }, new_chat_member: { status: "kicked" } } }),
  });
  assert(kick.status === 200, "kick update should return 200");
  const revokedStatus = await request("/api/v1/telegram/link/status", {
    headers: { authorization: `Bearer ${tokenA}` },
  });
  assert(revokedStatus.status === 200 && revokedStatus.body.state === "revoked", "kicked chat link should be revoked");

  const testChatId = loadEnv("TEST_TELEGRAM_CHAT_ID");
  let snapshotRoundtrip = "skipped (TEST_TELEGRAM_CHAT_ID not set)";
  if (testChatId) {
    const realLinkStart = await request("/api/v1/telegram/link/start", {
      method: "POST",
      headers: { authorization: `Bearer ${tokenA}` },
    });
    assert(realLinkStart.status === 200, "real chat link/start failed");
    const realCode = new URL(realLinkStart.body.deep_link).searchParams.get("start");
    const realChatStart = await request("/api/v1/telegram/webhook", {
      method: "POST",
      headers: { "content-type": "application/json", "x-telegram-bot-api-secret-token": secret },
      body: JSON.stringify({ message: { text: `/start ${realCode}`, chat: { id: Number(testChatId) } } }),
    });
    assert(realChatStart.status === 200, "real chat /start failed");

    const snapshot = await request("/api/v1/index-snapshots", {
      method: "POST",
      headers: { authorization: `Bearer ${tokenA}`, "content-type": "application/json" },
      body: JSON.stringify({ kind: "manual", sequence: Date.now(), chunk_count: 1 }),
    });
    assert(snapshot.status === 201, `snapshot create failed ${snapshot.status}`);
    const snapshotId = snapshot.body.snapshot.id;

    const key = crypto.randomBytes(32);
    const iv = crypto.randomBytes(12);
    const plaintext = Buffer.from("televault-snapshot-roundtrip");
    const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final(), cipher.getAuthTag()]);
    const envelope = Buffer.concat([iv, ciphertext]);
    const upload = await request(`/api/v1/index-snapshots/${snapshotId}/chunks/0`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${tokenA}`,
        "content-type": "application/octet-stream",
        "content-length": String(envelope.length),
        "x-televault-ciphertext-sha256": crypto.createHash("sha256").update(envelope).digest("base64"),
      },
      body: envelope,
    });
    assert(upload.status === 200, `snapshot chunk upload failed ${upload.status}: ${JSON.stringify(upload.body)}`);

    const pin = await request(`/api/v1/index-snapshots/${snapshotId}/pin`, {
      method: "POST",
      headers: { authorization: `Bearer ${tokenA}`, "content-type": "application/json" },
      body: JSON.stringify({ telegram_message_id: upload.body.telegram_message_id, telegram_file_id: upload.body.telegram_file_id }),
    });
    assert(pin.status === 200, `snapshot pin failed ${pin.status}`);

    const downloaded = await request(`/api/v1/index-snapshots/${snapshotId}/chunks/0`, {
      headers: { authorization: `Bearer ${tokenA}` },
    });
    assert(downloaded.status === 200, `snapshot download failed ${downloaded.status}`);
    snapshotRoundtrip = "completed";
  }

  const bFolders = await request("/api/v1/folders", {
    headers: { authorization: `Bearer ${tokenB}` },
  });
  assert(bFolders.status === 200, "user B folders/list failed");

  const missingSnapshot = await request("/api/v1/index-snapshots", {
    method: "POST",
    headers: { authorization: `Bearer ${tokenB}`, "content-type": "application/json" },
    body: JSON.stringify({ kind: "manual" }),
  });
  assert(missingSnapshot.status === 400, `missing snapshot fields expected 400, got ${missingSnapshot.status}`);

  const crossUserSnapshot = await request("/api/v1/index-snapshots/not-a-uuid/chunks/0", {
    method: "PUT",
    headers: { authorization: `Bearer ${tokenB}`, "content-type": "application/json", "x-televault-ciphertext-sha256": crypto.randomBytes(32).toString("base64") },
    body: JSON.stringify({}),
  });
  assert([400, 404].includes(crossUserSnapshot.status), `cross-user snapshot expected 400/404, got ${crossUserSnapshot.status}`);

  console.log(JSON.stringify({ ok: true, badSecret: badSecret.status, validStart: startUpdate.status, plainStart: plainStart.status, invalidStart: invalidStart.status, snapshotRoundtrip }));
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : "integration failed");
  process.exitCode = 1;
});
