$ErrorActionPreference = "Stop"

Write-Host "Starting Phase 1 integration stack..."
docker compose -f docker-compose.yml -f docker-compose.integration.yml up -d --build
try {
  $ready = $false
  for ($i = 0; $i -lt 60; $i++) {
    docker compose -f docker-compose.yml -f docker-compose.integration.yml exec -T backend node -e "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 2
  }
  if (-not $ready) { throw "Backend did not become healthy" }
  docker compose -f docker-compose.yml -f docker-compose.integration.yml exec -T backend sh -lc "npm run migrate && node /app/test-runner/phase1-integration-runner.js"
} finally {
  docker compose -f docker-compose.yml -f docker-compose.integration.yml down
}
