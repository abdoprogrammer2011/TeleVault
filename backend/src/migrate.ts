import fs from "node:fs/promises";
import path from "node:path";
import { pool } from "./db.js";

async function main() {
  const dir = path.resolve(process.cwd(), "migrations");
  const files = (await fs.readdir(dir)).filter((x) => x.endsWith(".sql")).sort();
  await pool.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
    name text PRIMARY KEY,
    applied_at timestamptz NOT NULL DEFAULT now()
  )`);
  for (const file of files) {
    const applied = await pool.query("SELECT 1 FROM schema_migrations WHERE name=$1", [file]);
    if (applied.rowCount) continue;

    const tableForMigration: Record<string, string> = {
      "001_phase1.sql": "users",
      "002_phase2.sql": "folders",
      "003_phase4.sql": "shares",
      "004_phase1_hardening.sql": "totp_backup_codes",
    };
    const markerTable = tableForMigration[file];
    if (markerTable) {
      const exists = await pool.query(
        "SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=$1",
        [markerTable]);
      if (exists.rowCount) {
        await pool.query("INSERT INTO schema_migrations(name) VALUES($1) ON CONFLICT(name) DO NOTHING", [file]);
        continue;
      }
    }
    await pool.query(await fs.readFile(path.join(dir, file), "utf8"));
    await pool.query("INSERT INTO schema_migrations(name) VALUES($1) ON CONFLICT(name) DO NOTHING", [file]);
  }
  await pool.end();
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
