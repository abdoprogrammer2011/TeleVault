import { describe, expect, it } from "vitest";
import { createDatabaseConnection } from "../src/database_connection.js";

const databaseUrl = "postgresql://user:password@db.example:6543/televault";
const pem = "-----BEGIN CERTIFICATE-----\nYWJj\n-----END CERTIFICATE-----";

describe("PostgreSQL connection TLS configuration", () => {
  it("removes sslmode from the URL and requires verified TLS", () => {
    const result = createDatabaseConnection(`${databaseUrl}?sslmode=require&application_name=televault`);

    expect(result.connectionString).not.toContain("sslmode");
    expect(result.connectionString).toContain("application_name=televault");
    expect(result.ssl).toEqual({ rejectUnauthorized: true });
    expect(result.sslModeLog).toBe("verified with system trust store");
  });

  it("normalizes escaped-newline and base64 PEM certificates", () => {
    const escaped = createDatabaseConnection(databaseUrl, pem.replace(/\n/g, "\\n"), "false", "production");
    const encoded = createDatabaseConnection(databaseUrl, Buffer.from(pem).toString("base64"), "false", "production");

    expect(escaped.ssl).toEqual({ ca: pem, rejectUnauthorized: true });
    expect(encoded.ssl).toEqual({ ca: pem, rejectUnauthorized: true });
    expect(escaped.sslModeLog).toBe("verified with DATABASE_SSL_CA");
  });

  it("rejects insecure TLS outside development or test", () => {
    expect(() => createDatabaseConnection(databaseUrl, undefined, "true", "production"))
      .toThrow("allowed only with NODE_ENV=development or test");
    expect(createDatabaseConnection(databaseUrl, undefined, "true", "development").ssl)
      .toEqual({ rejectUnauthorized: false });
  });

  it("supports disabling TLS explicitly and rejects conflicting URL TLS settings", () => {
    expect(createDatabaseConnection(`${databaseUrl}?sslmode=disable`).ssl).toBe(false);
    expect(createDatabaseConnection(`${databaseUrl}?sslmode=require`, pem).ssl)
      .toEqual({ ca: pem, rejectUnauthorized: true });
    expect(() => createDatabaseConnection(`${databaseUrl}?sslmode=disable`, pem))
      .toThrow("conflicts with the configured PostgreSQL TLS options");
    expect(() => createDatabaseConnection(`${databaseUrl}?sslrootcert=/tmp/root.pem`))
      .toThrow("Use DATABASE_SSL_CA");
    expect(() => createDatabaseConnection(databaseUrl, "not-a-certificate"))
      .toThrow("PEM or base64-encoded PEM");
  });
});
