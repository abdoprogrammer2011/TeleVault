$ErrorActionPreference = "Stop"

Push-Location "$PSScriptRoot/../backend"
try {
  npm audit --audit-level=high
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
  Pop-Location
}
