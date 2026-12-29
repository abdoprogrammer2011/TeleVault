import { afterEach, describe, expect, it } from "vitest";
import {
  hashPassword,
  PasswordHashUnavailableError,
  passwordHashNeedsRehash,
  verifyPassword,
} from "../src/auth.js";

const originalDriver = process.env.PASSWORD_HASH_DRIVER;

afterEach(() => {
  if (originalDriver === undefined) {
    delete process.env.PASSWORD_HASH_DRIVER;
  } else {
    process.env.PASSWORD_HASH_DRIVER = originalDriver;
  }
});

describe("login password hashing", () => {
  it("uses the portable PBKDF2 format when selected", async () => {
    process.env.PASSWORD_HASH_DRIVER = "pbkdf2";
    const password = "correct horse battery staple";
    const hash = await hashPassword(password);

    expect(hash.verifier.toString()).toMatch(/^tvpbkdf2\$1\$/);
    expect(hash.params).toMatchObject({ algorithm: "pbkdf2-sha256", version: 1 });
    expect(await verifyPassword(password, hash.verifier)).toBe(true);
    expect(await verifyPassword("wrong password", hash.verifier)).toBe(false);
    expect(await passwordHashNeedsRehash(hash.verifier)).toBe(false);
  });

  it("auto-selects an available hashing backend", async () => {
    delete process.env.PASSWORD_HASH_DRIVER;
    const password = "automatic backend selection";
    const hash = await hashPassword(password);
    expect(hash.verifier.toString()).toMatch(/^(\$argon2id\$|tvpbkdf2\$1\$)/);
    expect(await verifyPassword(password, hash.verifier)).toBe(true);
  });

  it("verifies and migrates Argon2id hashes when the native addon is available", async () => {
    process.env.PASSWORD_HASH_DRIVER = "argon2";
    const password = "existing argon2 account password";
    let legacy: Awaited<ReturnType<typeof hashPassword>>;
    try {
      legacy = await hashPassword(password);
    } catch (error) {
      expect(error).toBeInstanceOf(PasswordHashUnavailableError);
      return;
    }

    expect(legacy.verifier.toString()).toMatch(/^\$argon2id\$/);
    expect(await verifyPassword(password, legacy.verifier)).toBe(true);

    process.env.PASSWORD_HASH_DRIVER = "pbkdf2";
    expect(await passwordHashNeedsRehash(legacy.verifier)).toBe(true);
    const migrated = await hashPassword(password);
    expect(await verifyPassword(password, migrated.verifier)).toBe(true);
    expect(await passwordHashNeedsRehash(migrated.verifier)).toBe(false);
  });
});
