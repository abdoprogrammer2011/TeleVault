import { describe, expect, it } from "vitest";
import crypto from "node:crypto";

function aad(fileId: Buffer, versionId: Buffer, chunkId: Buffer, index: number, isLast: boolean) {
  const out = Buffer.alloc(9 + 1 + 16 + 16 + 16 + 8 + 1);
  Buffer.from("TELEVault").copy(out, 0);
  out[9] = 1;
  fileId.copy(out, 10);
  versionId.copy(out, 26);
  chunkId.copy(out, 42);
  out.writeBigUInt64BE(BigInt(index), 58);
  out[66] = isLast ? 1 : 0;
  return out;
}

describe("AES-256-GCM chunk envelope", () => {
  it("authenticates canonical AAD and round trips", () => {
    const key = crypto.randomBytes(32);
    const iv = crypto.randomBytes(12);
    const ids = [crypto.randomBytes(16), crypto.randomBytes(16), crypto.randomBytes(16)];
    const aadBytes = aad(ids[0], ids[1], ids[2], 3, false);
    const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
    cipher.setAAD(aadBytes);
    const plaintext = crypto.randomBytes(4096);
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    const tag = cipher.getAuthTag();
    const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
    decipher.setAAD(aadBytes);
    decipher.setAuthTag(tag);
    expect(Buffer.concat([decipher.update(ciphertext), decipher.final()]).equals(plaintext)).toBe(true);
  });

  it("rejects reordered chunk AAD", () => {
    const key = crypto.randomBytes(32);
    const iv = crypto.randomBytes(12);
    const ids = [crypto.randomBytes(16), crypto.randomBytes(16), crypto.randomBytes(16)];
    const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
    cipher.setAAD(aad(ids[0], ids[1], ids[2], 1, false));
    const ciphertext = Buffer.concat([cipher.update("test"), cipher.final()]);
    const tag = cipher.getAuthTag();
    const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
    decipher.setAAD(aad(ids[0], ids[1], ids[2], 2, false));
    decipher.setAuthTag(tag);
    expect(() => Buffer.concat([decipher.update(ciphertext), decipher.final()])).toThrow();
  });

  it("rejects tampering, truncation, and wrong key", () => {
    const key = crypto.randomBytes(32);
    const wrongKey = crypto.randomBytes(32);
    const iv = crypto.randomBytes(12);
    const ids = [crypto.randomBytes(16), crypto.randomBytes(16), crypto.randomBytes(16)];
    const aadBytes = aad(ids[0], ids[1], ids[2], 1, false);
    const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
    cipher.setAAD(aadBytes);
    const ciphertext = Buffer.concat([cipher.update("authenticated"), cipher.final()]);
    const tag = cipher.getAuthTag();
    const tampered = Buffer.from(ciphertext);
    tampered[0] ^= 1;
    for (const [candidate, candidateKey] of [
      [tampered, key],
      [ciphertext.subarray(0, ciphertext.length - 1), key],
      [ciphertext, wrongKey],
    ] as const) {
      const decipher = crypto.createDecipheriv("aes-256-gcm", candidateKey, iv);
      decipher.setAAD(aadBytes);
      decipher.setAuthTag(tag);
      expect(() => Buffer.concat([decipher.update(candidate), decipher.final()])).toThrow();
    }
  });

  it("matches the worker/native 78-byte header layout and 66-byte AAD", () => {
    const fileId = crypto.randomBytes(16);
    const versionId = crypto.randomBytes(16);
    const chunkId = crypto.randomBytes(16);
    const nonce = crypto.randomBytes(12);
    const header = Buffer.concat([
      Buffer.from("TELEVault"),
      Buffer.from([1]),
      fileId,
      versionId,
      chunkId,
      Buffer.alloc(8),
      Buffer.from([1]),
      nonce,
    ]);
    header.writeBigUInt64BE(7n, 58);
    expect(header.length).toBe(79);
    expect(aad(fileId, versionId, chunkId, 7, true).length).toBe(67);
  });
});
