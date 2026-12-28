import argon2 from "argon2";
import crypto from "node:crypto";
import { authenticator } from "otplib";

export async function hashLoginPassword(password: string, salt?: Buffer) {
  const usedSalt = salt ?? crypto.randomBytes(16);
  const params = { type: argon2.argon2id, memoryCost: 19456, timeCost: 2, parallelism: 1, hashLength: 32 };
  const hash = await argon2.hash(password, { ...params, salt: usedSalt, raw: false });
  return { verifier: Buffer.from(hash), salt: usedSalt, params };
}

export async function verifyLoginPassword(password: string, verifier: Buffer) {
  return argon2.verify(verifier.toString("utf8"), password);
}

export function verifyTotp(secret: string, code: string) {
  return authenticator.check(code, secret);
}

export function totpSecret() {
  return authenticator.generateSecret();
}

export function encryptTotpSecret(secret: string, masterKeyHex: string) {
  const key = Buffer.from(masterKeyHex, "hex");
  if (key.length !== 32) throw new Error("TOTP_MASTER_KEY must be 32-byte hex");
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  const ciphertext = Buffer.concat([cipher.update(secret, "utf8"), cipher.final()]);
  return Buffer.concat([iv, cipher.getAuthTag(), ciphertext]);
}

export function decryptTotpSecret(envelope: Buffer, masterKeyHex: string) {
  const key = Buffer.from(masterKeyHex, "hex");
  if (key.length !== 32) throw new Error("TOTP_MASTER_KEY must be 32-byte hex");
  const iv = envelope.subarray(0, 12);
  const tag = envelope.subarray(12, 28);
  const ciphertext = envelope.subarray(28);
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]).toString("utf8");
}

export function sha256(value: string | Buffer) {
  return crypto.createHash("sha256").update(value).digest();
}
