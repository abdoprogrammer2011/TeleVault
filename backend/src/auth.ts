import crypto from "node:crypto";
import { authenticator } from "otplib";

const argon2Params = { memoryCost: 19456, timeCost: 2, parallelism: 1, hashLength: 32 };
const pbkdf2Params = { iterations: 600_000, hashLength: 32 };
const pbkdf2Prefix = "tvpbkdf2$1$";

type PasswordHashBackend =
  | { driver: "argon2"; argon2: typeof import("argon2") }
  | { driver: "pbkdf2" };

let argon2Module: Promise<typeof import("argon2")> | undefined;

export class PasswordHashUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "PasswordHashUnavailableError";
  }
}

function requestedPasswordHashDriver(): "auto" | "argon2" | "pbkdf2" {
  const driver = process.env.PASSWORD_HASH_DRIVER ?? "auto";
  if (driver === "auto" || driver === "argon2" || driver === "pbkdf2") return driver;
  throw new Error("PASSWORD_HASH_DRIVER must be auto, argon2, or pbkdf2");
}

function loadArgon2() {
  return (argon2Module ??= import("argon2"));
}

function isArgon2Unavailable(error: unknown) {
  if (!(error instanceof Error)) return false;
  const code = (error as NodeJS.ErrnoException).code;
  return code === "ERR_DLOPEN_FAILED" || /No native build was found/.test(error.message);
}

async function passwordHashBackend(): Promise<PasswordHashBackend> {
  const driver = requestedPasswordHashDriver();
  if (driver === "pbkdf2") return { driver };
  try {
    return { driver: "argon2", argon2: await loadArgon2() };
  } catch (error) {
    if (!isArgon2Unavailable(error)) throw error;
    if (driver === "argon2") {
      throw new PasswordHashUnavailableError("The Argon2 native module is unavailable in this runtime");
    }
    return { driver: "pbkdf2" };
  }
}

async function derivePbkdf2(password: string, salt: Buffer) {
  const subtle = crypto.webcrypto?.subtle;
  if (!subtle) throw new Error("WebCrypto PBKDF2 is unavailable in this runtime");
  const key = await subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"],
  );
  const derived = await subtle.deriveBits(
    {
      name: "PBKDF2",
      hash: "SHA-256",
      salt: Uint8Array.from(salt),
      iterations: pbkdf2Params.iterations,
    },
    key,
    pbkdf2Params.hashLength * 8,
  );
  return Buffer.from(derived);
}

export async function hashPassword(password: string) {
  const webcrypto = crypto.webcrypto;
  if (!webcrypto?.getRandomValues) throw new Error("WebCrypto secure random generation is unavailable");
  const salt = Buffer.from(webcrypto.getRandomValues(new Uint8Array(16)));
  const backend = await passwordHashBackend();
  if (backend.driver === "argon2") {
    const verifier = await backend.argon2.hash(password, {
      type: backend.argon2.argon2id,
      ...argon2Params,
      salt,
    });
    return {
      verifier: Buffer.from(verifier),
      salt,
      params: { algorithm: "argon2id", ...argon2Params },
    };
  }

  const digest = await derivePbkdf2(password, salt);
  return {
    verifier: Buffer.from(`${pbkdf2Prefix}${salt.toString("base64url")}$${digest.toString("base64url")}`),
    salt,
    params: { algorithm: "pbkdf2-sha256", version: 1, ...pbkdf2Params },
  };
}

export async function verifyPassword(password: string, verifier: Buffer) {
  const encoded = verifier.toString("utf8");
  if (encoded.startsWith("$argon2id$")) {
    let argon2: typeof import("argon2");
    try {
      argon2 = await loadArgon2();
    } catch (error) {
      if (isArgon2Unavailable(error)) {
        throw new PasswordHashUnavailableError(
          "This Argon2 credential must be migrated on a runtime with the Argon2 native module",
        );
      }
      throw error;
    }
    return argon2.verify(encoded, password);
  }

  if (!encoded.startsWith(pbkdf2Prefix)) return false;
  const [saltText, digestText, extra] = encoded.slice(pbkdf2Prefix.length).split("$");
  if (extra !== undefined || !saltText || !digestText ||
      !/^[A-Za-z0-9_-]+$/.test(saltText) || !/^[A-Za-z0-9_-]+$/.test(digestText)) {
    return false;
  }
  const salt = Buffer.from(saltText, "base64url");
  const expected = Buffer.from(digestText, "base64url");
  if (salt.length !== 16 || expected.length !== pbkdf2Params.hashLength ||
      salt.toString("base64url") !== saltText || expected.toString("base64url") !== digestText) {
    return false;
  }
  const actual = await derivePbkdf2(password, salt);
  return crypto.timingSafeEqual(actual, expected);
}

export async function passwordHashNeedsRehash(verifier: Buffer) {
  const backend = await passwordHashBackend();
  const encoded = verifier.toString("utf8");
  const currentScheme = encoded.startsWith("$argon2id$")
    ? "argon2"
    : encoded.startsWith(pbkdf2Prefix)
      ? "pbkdf2"
      : "unknown";
  return currentScheme !== backend.driver;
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
