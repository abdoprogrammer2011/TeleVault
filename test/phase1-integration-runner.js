import crypto from "node:crypto";
import pg from "pg";
import argon2 from "argon2";

const baseUrl = process.env.TEST_BACKEND_URL ?? "http://127.0.0.1:3000";

function randomId() {
  return crypto.randomBytes(16).toString("base64");
}

async function jsonRequest(path, options = {}) {
  const response = await fetch(`${baseUrl}${path}`, options);
  const text = await response.text();
  const body = text ? JSON.parse(text) : {};
  if (!response.ok) throw new Error(`${response.status} ${path}: ${text}`);
  return body;
}

function canonicalAad(fileId, versionId, chunkId, index, isLast) {
  const aad = Buffer.alloc(67);
  Buffer.from("TELEVault").copy(aad, 0);
  aad[9] = 1;
  fileId.copy(aad, 10);
  versionId.copy(aad, 26);
  chunkId.copy(aad, 42);
  aad.writeBigUInt64BE(BigInt(index), 58);
  aad[66] = isLast ? 1 : 0;
  return aad;
}

async function main() {
  const pool = new pg.Pool({ connectionString: process.env.DATABASE_URL });
  await pool.query("DELETE FROM users WHERE login_email=$1", ["phase1-test@example.com"]);

  const mk = crypto.randomBytes(32);
  const passwordSalt = crypto.randomBytes(16);
  const recoverySalt = crypto.randomBytes(16);
  const passwordKek = await argon2.hash("Test-Encryption-Password-2026!", {
    type: argon2.argon2id,
    memoryCost: 19456,
    timeCost: 2,
    parallelism: 1,
    hashLength: 32,
    salt: passwordSalt,
    raw: true,
  });
  const recoveryKek = await argon2.hash("Test-Recovery-Key-2026!", {
    type: argon2.argon2id,
    memoryCost: 19456,
    timeCost: 2,
    parallelism: 1,
    hashLength: 32,
    salt: recoverySalt,
    raw: true,
  });
  const wrapMk = (kek) => {
    const iv = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv("aes-256-gcm", Buffer.from(kek), iv);
    const ciphertext = Buffer.concat([cipher.update(mk), cipher.final()]);
    return Buffer.concat([iv, ciphertext, cipher.getAuthTag()]);
  };
  const passwordWrap = wrapMk(passwordKek);
  const recoveryWrap = wrapMk(recoveryKek);
  await jsonRequest("/api/v1/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      login_email: "phase1-test@example.com",
      login_password: "Test-Login-Password-2026!",
      mk_password_wrap: passwordWrap.toString("base64"),
      mk_password_wrap_salt: passwordSalt.toString("base64"),
      mk_password_wrap_kdf_params: { format: 1, memory: 19456, time: 2, parallelism: 1 },
      mk_recovery_wrap: recoveryWrap.toString("base64"),
      mk_recovery_wrap_salt: recoverySalt.toString("base64"),
      mk_recovery_wrap_kdf_params: { format: 1, memory: 19456, time: 2, parallelism: 1 },
      recovery_key_id: crypto.randomUUID(),
    }),
  });

  const login = await jsonRequest("/api/v1/auth/login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ login_email: "phase1-test@example.com", login_password: "Test-Login-Password-2026!" }),
  });
  const auth = { authorization: `Bearer ${login.access_token}`, "content-type": "application/json" };

  const user = await pool.query("SELECT id FROM users WHERE login_email=$1", ["phase1-test@example.com"]);
  await pool.query(
    "INSERT INTO telegram_links(user_id,chat_id,state,linked_at) VALUES($1,$2,'linked',now())",
    [user.rows[0].id, 123456789]);

  const file = await jsonRequest("/api/v1/files", {
    method: "POST",
    headers: auth,
    body: JSON.stringify({ random_file_id: randomId(), encrypted_metadata: crypto.randomBytes(64).toString("base64") }),
  });
  const version = await jsonRequest(`/api/v1/files/${file.file_id}/versions`, {
    method: "POST",
    headers: auth,
    body: JSON.stringify({
      random_version_id: randomId(),
      chunk_size: 4096,
      wire_budget: 19 * 1024 * 1024,
      header_format: "televault-chunk-v1",
      algorithm: "AES-256-GCM",
      wrapped_file_key: crypto.randomBytes(48).toString("base64"),
      encrypted_metadata: crypto.randomBytes(64).toString("base64"),
    }),
  });

  const source = crypto.randomBytes(8192);
  const fileKey = crypto.randomBytes(32);
  const fileIdEnvelope = crypto.randomBytes(16);
  const versionIdEnvelope = crypto.randomBytes(16);
  const chunkIds = [crypto.randomBytes(16), crypto.randomBytes(16)];
  for (let index = 0; index < 2; index++) {
    const plain = source.subarray(index * 4096, (index + 1) * 4096);
    const iv = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv("aes-256-gcm", fileKey, iv);
    cipher.setAAD(canonicalAad(fileIdEnvelope, versionIdEnvelope, chunkIds[index], index, index === 1));
    const ciphertext = Buffer.concat([cipher.update(plain), cipher.final()]);
    const tag = cipher.getAuthTag();
    const header = Buffer.alloc(79);
    Buffer.from("TELEVault").copy(header, 0);
    header[9] = 1;
    fileIdEnvelope.copy(header, 10);
    versionIdEnvelope.copy(header, 26);
    chunkIds[index].copy(header, 42);
    header.writeBigUInt64BE(BigInt(index), 58);
    header[66] = index === 1 ? 1 : 0;
    iv.copy(header, 67);
    const envelope = Buffer.concat([header, ciphertext, tag]);
    const hash = crypto.createHash("sha256").update(envelope).digest("base64");
    const uploadHeaders = {
      authorization: auth.authorization,
      "content-type": "application/octet-stream",
      "content-length": String(envelope.length),
      "idempotency-key": crypto.randomUUID(),
      "x-televault-chunk-id": chunkIds[index].toString("base64url"),
      "x-televault-ciphertext-sha256": hash,
      "x-televault-is-last": index === 1 ? "true" : "false",
    };
    const uploadChunk = () => jsonRequest(
      `/api/v1/files/${file.file_id}/versions/${version.version_id}/chunks/${index}`,
      { method: "PUT", headers: uploadHeaders, body: envelope },
    );
    let uploaded;
    try {
      uploaded = await uploadChunk();
    } catch (error) {
      if (index !== 0 || !String(error).includes("500")) throw error;
      uploaded = await uploadChunk();
    }
    const replayed = await uploadChunk();
    if (!uploaded.confirmed || !replayed.confirmed ||
        uploaded.telegram_file_id !== replayed.telegram_file_id) {
      throw new Error(`chunk ${index} retry was not idempotently confirmed`);
    }
  }

  const restoredChunks = [];
  for (let index = 0; index < 2; index++) {
    const response = await fetch(`${baseUrl}/api/v1/files/${file.file_id}/versions/${version.version_id}/chunks/${index}`, {
      headers: { authorization: auth.authorization },
    });
    if (!response.ok) throw new Error(`download chunk ${index} failed: ${await response.text()}`);
    const envelope = Buffer.from(await response.arrayBuffer());
    const iv = envelope.subarray(67, 79);
    const ciphertext = envelope.subarray(79, envelope.length - 16);
    const tag = envelope.subarray(envelope.length - 16);
    const decipher = crypto.createDecipheriv("aes-256-gcm", fileKey, iv);
    decipher.setAAD(canonicalAad(fileIdEnvelope, versionIdEnvelope, chunkIds[index], index, index === 1));
    decipher.setAuthTag(tag);
    restoredChunks.push(Buffer.concat([decipher.update(ciphertext), decipher.final()]));
  }

  const sourceHash = crypto.createHash("sha256").update(source).digest("hex");
  const restoredHash = crypto.createHash("sha256").update(Buffer.concat(restoredChunks)).digest("hex");
  if (sourceHash !== restoredHash) throw new Error("source/restored hash mismatch");

  console.log(JSON.stringify({ ok: true, sourceHash, restoredHash }));
  await pool.end();
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
