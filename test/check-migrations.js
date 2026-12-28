import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const migrationsDir = path.join(root, "backend", "migrations");
const files = fs.readdirSync(migrationsDir).filter((name) => name.endsWith(".sql")).sort();
if (!files.length) throw new Error("No migrations found");

const sql = files.map((name) => `-- ${name}\n${fs.readFileSync(path.join(migrationsDir, name), "utf8")}`).join("\n");
const created = new Set([...sql.matchAll(/CREATE TABLE(?: IF NOT EXISTS)?\s+([a-zA-Z0_9]+)/g)].map((match) => match[1]));
const referenced = [...sql.matchAll(/REFERENCES\s+([a-zA-Z0_9]+)/g)].map((match) => match[1]);
const missing = [...new Set(referenced.filter((table) => table !== "shares" && !created.has(table)))];
if (missing.length) throw new Error(`Unresolved migration table references: ${missing.join(", ")}`);

for (const required of ["users", "files", "file_versions", "chunks", "folders", "file_dedup", "shares", "totp_backup_codes"]) {
  if (!created.has(required)) throw new Error(`Required migration table missing: ${required}`);
}

console.log(`Migration/static consistency OK (${files.length} files, ${created.size} tables, ${referenced.length} FK references)`);
