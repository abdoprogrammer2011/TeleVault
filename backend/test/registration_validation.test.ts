import { describe, expect, it } from "vitest";
import { validateRegistrationRequest } from "../src/registration_validation.js";

const validRequest = {
  login_email: " User+tag@Example.com ",
  login_password: "Test-Login-Password-2026!",
  mk_password_wrap: Buffer.alloc(60).toString("base64"),
  mk_password_wrap_salt: Buffer.alloc(16).toString("base64"),
  mk_password_wrap_kdf_params: { format: 1, memory: 19456, time: 2, parallelism: 1 },
  mk_recovery_wrap: Buffer.alloc(60).toString("base64"),
  mk_recovery_wrap_salt: Buffer.alloc(16).toString("base64"),
  mk_recovery_wrap_kdf_params: { format: 1, memory: 19456, time: 2, parallelism: 1 },
  recovery_key_id: "8a48db6d-2675-4db4-b975-3e87e5665da4",
};

describe("registration request validation", () => {
  it("accepts the Flutter client fields and normalizes email", () => {
    const result = validateRegistrationRequest(validRequest);

    expect(result.errors).toBeNull();
    expect(result.value?.login_email).toBe("user+tag@example.com");
  });

  it("returns field-specific errors for common invalid credentials and envelopes", () => {
    const result = validateRegistrationRequest({
      ...validRequest,
      login_email: "not-an-email",
      login_password: "short",
      mk_password_wrap: "not-base64",
      recovery_key_id: "not-a-uuid",
    });

    expect(result.value).toBeNull();
    expect(result.errors).toMatchObject({
      login_email: expect.any(String),
      login_password: expect.any(String),
      mk_password_wrap: expect.any(String),
      recovery_key_id: expect.any(String),
    });
  });

  it("requires a JSON object instead of missing or array bodies", () => {
    expect(validateRegistrationRequest(undefined).errors).toEqual({
      body: "Request body must be a JSON object",
    });
    expect(validateRegistrationRequest([]).errors).toEqual({
      body: "Request body must be a JSON object",
    });
  });
});
