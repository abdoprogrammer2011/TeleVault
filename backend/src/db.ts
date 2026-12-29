import pg from "pg";
import { config } from "./config.js";
import { createDatabaseConnection } from "./database_connection.js";

const databaseConnection = createDatabaseConnection(
  config.databaseUrl,
  process.env.DATABASE_SSL_CA,
  process.env.DATABASE_SSL_ALLOW_INSECURE,
  process.env.NODE_ENV,
);
console.info(`PostgreSQL SSL mode: ${databaseConnection.sslModeLog}`);

export const pool = new pg.Pool({
  connectionString: databaseConnection.connectionString,
  ssl: databaseConnection.ssl,
  max: Number(process.env.DB_POOL_SIZE ?? 20),
});

export async function transaction<T>(
  fn: (client: pg.PoolClient) => Promise<T>,
): Promise<T> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const result = await fn(client);
    await client.query("COMMIT");
    return result;
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}
