if ($env:BESIDE_ALLOW_PUBLISH -ne "1") {
    Write-Error "[SAFETY GUARD] scripts/publish_gumroad.ps1 is disabled unless BESIDE_ALLOW_PUBLISH=1 is set."
    exit 1
}

# Gumroad Landing Page Preview & Publish Script for product tptlai (Beside Pro)
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

Write-Host "=== 1. Checking Gumroad CLI Authentication Status ===" -ForegroundColor Cyan
$authStatus = & gumroad auth status --json --no-input --non-interactive 2>$null | ConvertFrom-Json

if (-not $authStatus -or -not $authStatus.authenticated) {
    Write-Host "Gumroad CLI is not authenticated yet." -ForegroundColor Yellow
    Write-Host "Starting browser authorization flow..." -ForegroundColor Yellow
    & gumroad auth login --web
}

Write-Host "=== 2. Running Gumroad Server-Side Sanitizer Preview ===" -ForegroundColor Cyan
$previewOutput = & gumroad products page preview tptlai ./marketing/platforms/gumroad/landing.html --json --no-input --non-interactive 2>&1
Write-Host $previewOutput

Write-Host "=== 3. Publishing Custom Landing Page ===" -ForegroundColor Cyan
$publishOutput = & gumroad products page publish tptlai ./marketing/platforms/gumroad/landing.html --json --no-input --non-interactive 2>&1
Write-Host $publishOutput

Write-Host "=== 4. Fetching Live Public URL ===" -ForegroundColor Cyan
$urlOutput = & gumroad products page url tptlai --json --no-input --non-interactive 2>&1
Write-Host $urlOutput

Write-Host "Done! Custom landing page for Beside Pro (tptlai) is live." -ForegroundColor Green
