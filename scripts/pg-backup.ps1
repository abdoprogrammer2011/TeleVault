param(
  [Parameter(Mandatory=$true)][string]$BackupPath
)
$ErrorActionPreference = "Stop"
if (-not $env:DATABASE_URL) { throw "DATABASE_URL is required" }
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$file = Join-Path $BackupPath "televault-$stamp.dump"
New-Item -ItemType Directory -Force -Path $BackupPath | Out-Null
pg_dump --dbname=$env:DATABASE_URL --format=custom --compress=9 --file=$file
Write-Host "Backup created: $file"
