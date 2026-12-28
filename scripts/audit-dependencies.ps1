$ErrorActionPreference = "Stop"

Push-Location "$PSScriptRoot/../backend"
try {
  npm audit --omit=dev
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally { Pop-Location }
