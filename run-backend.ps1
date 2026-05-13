$ErrorActionPreference = "Stop"
$backend = Join-Path $PSScriptRoot "foodresq-connect-feed-main\backend"
if (-not (Test-Path (Join-Path $backend "pom.xml"))) {
    Write-Error "pom.xml not found at: $backend"
}
Push-Location $backend
try {
    & mvn @args spring-boot:run
} finally {
    Pop-Location
}
