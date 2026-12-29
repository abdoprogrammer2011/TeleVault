export type DatabaseSslOptions = false | {
  ca?: string;
  rejectUnauthorized: boolean;
};

const sslModes = new Set(["disable", "allow", "prefer", "require", "verify-ca", "verify-full"]);
const unsupportedTlsParams = ["sslrootcert", "sslcert", "sslkey", "sslpassword", "sslnegotiation"];

function normalizeCa(raw: string | undefined): string | undefined {
  if (!raw?.trim()) return undefined;
  const value = raw.trim().replace(/\\r\\n/g, "\n").replace(/\\n/g, "\n").replace(/\\r/g, "\r");
  if (value.includes("-----BEGIN CERTIFICATE-----")) {
    if (!value.includes("-----END CERTIFICATE-----")) {
      throw new Error("DATABASE_SSL_CA must contain a complete PEM certificate");
    }
    return value;
  }

  const encoded = value.replace(/\s/g, "");
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) {
    throw new Error("DATABASE_SSL_CA must be PEM or base64-encoded PEM");
  }
  const decoded = Buffer.from(encoded, "base64").toString("utf8").trim();
  if (!decoded.includes("-----BEGIN CERTIFICATE-----") ||
      !decoded.includes("-----END CERTIFICATE-----")) {
    throw new Error("DATABASE_SSL_CA must be PEM or base64-encoded PEM");
  }
  return decoded;
}

export function createDatabaseConnection(
  databaseUrl: string,
  caValue?: string,
  allowInsecureValue?: string,
  nodeEnv?: string,
) {
  if (!databaseUrl.trim()) throw new Error("DATABASE_URL is required");

  let url: URL;
  try {
    url = new URL(databaseUrl);
  } catch {
    throw new Error("DATABASE_URL must be a valid PostgreSQL connection URL");
  }
  if (url.protocol !== "postgres:" && url.protocol !== "postgresql:") {
    throw new Error("DATABASE_URL must use the postgres or postgresql scheme");
  }

  const sslModeValues = url.searchParams.getAll("sslmode");
  const sslValues = url.searchParams.getAll("ssl");
  if (sslModeValues.length > 1 || sslValues.length > 1 ||
      (sslModeValues.length > 0 && sslValues.length > 0)) {
    throw new Error("DATABASE_URL must specify only one sslmode or ssl option");
  }
  for (const parameter of unsupportedTlsParams) {
    if (url.searchParams.has(parameter)) {
      throw new Error(`Use DATABASE_SSL_CA instead of the ${parameter} DATABASE_URL parameter`);
    }
  }

  let sslMode = sslModeValues[0]?.toLowerCase();
  if (sslValues.length === 1) {
    const value = sslValues[0].toLowerCase();
    if (value !== "true" && value !== "false") {
      throw new Error("DATABASE_URL ssl must be true or false");
    }
    sslMode = value === "true" ? "require" : "disable";
  }
  if (sslMode && !sslModes.has(sslMode)) {
    throw new Error("DATABASE_URL contains an unsupported sslmode");
  }
  url.searchParams.delete("sslmode");
  url.searchParams.delete("ssl");

  const ca = normalizeCa(caValue);
  const allowInsecure = (allowInsecureValue ?? "").trim().toLowerCase();
  if (allowInsecure !== "" && allowInsecure !== "true" && allowInsecure !== "false") {
    throw new Error("DATABASE_SSL_ALLOW_INSECURE must be true or false");
  }
  const insecureRequested = allowInsecure === "true";
  if (insecureRequested && nodeEnv !== "development" && nodeEnv !== "test") {
    throw new Error("DATABASE_SSL_ALLOW_INSECURE=true is allowed only with NODE_ENV=development or test");
  }
  if (ca && insecureRequested) {
    throw new Error("Choose DATABASE_SSL_CA or DATABASE_SSL_ALLOW_INSECURE, not both");
  }
  if (sslMode === "disable" && (ca || insecureRequested)) {
    throw new Error("DATABASE_URL sslmode=disable conflicts with the configured PostgreSQL TLS options");
  }

  let ssl: DatabaseSslOptions;
  let sslModeLog: string;
  if (ca) {
    ssl = { ca, rejectUnauthorized: true };
    sslModeLog = "verified with DATABASE_SSL_CA";
  } else if (insecureRequested) {
    ssl = { rejectUnauthorized: false };
    sslModeLog = "INSECURE (certificate verification disabled; non-production only)";
  } else if (sslMode && sslMode !== "disable") {
    ssl = { rejectUnauthorized: true };
    sslModeLog = "verified with system trust store";
  } else {
    ssl = false;
    sslModeLog = "disabled";
  }

  return { connectionString: url.toString(), ssl, sslModeLog };
}
