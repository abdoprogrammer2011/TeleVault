param(
  [Parameter(Mandatory=$true)][string]$BackupFile
)
$ErrorActionPreference = "Stop"
if (-not $env:DATABASE_URL) { throw "DATABASE_URL is required" }
if (-not (Test-Path $BackupFile)) { throw "Backup file not found" }
pg_restore --dbname=$env:DATABASE_URL --clean --if-exists --no-owner --no-privileges $BackupFile
