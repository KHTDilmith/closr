# Beside Pro License Server — Automated Cloudflare Worker + D1 Deployment Script
# Run from the repository root:
#   powershell -ExecutionPolicy Bypass -File web/deploy.ps1

if ($env:BESIDE_ALLOW_PUBLISH -ne "1") {
    Write-Error "[SAFETY GUARD] web/deploy.ps1 is disabled unless BESIDE_ALLOW_PUBLISH=1 is set."
    exit 1
}

$ErrorActionPreference = "Continue"
$WorkerDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $WorkerDir
$EnvFile = Join-Path $RepoRoot ".env.production.local"
$WranglerCmd = Join-Path $WorkerDir "node_modules\.bin\wrangler.cmd"

Push-Location $WorkerDir
try {
    if (-not (Test-Path $WranglerCmd)) {
        Write-Host "Installing npm dependencies..." -ForegroundColor Cyan
        cmd /c "npm install"
    }

    Write-Host "=== 1. Checking Cloudflare Wrangler Authentication ===" -ForegroundColor Cyan
    $whoamiOut = cmd /c "`"$WranglerCmd`" whoami 2>&1" | Out-String
    Write-Host $whoamiOut
    if ($whoamiOut -match "not authenticated" -or $LASTEXITCODE -ne 0) {
        Write-Host "Opening browser for Cloudflare login..." -ForegroundColor Yellow
        cmd /c "`"$WranglerCmd`" login"
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Cloudflare login did not complete. Exiting."
            exit 1
        }
    }

    Write-Host "`n=== 2. Ensuring D1 Database 'beside-licenses-db' Exists ===" -ForegroundColor Cyan
    $d1CreateOut = cmd /c "`"$WranglerCmd`" d1 create beside-licenses-db 2>&1" | Out-String
    Write-Host $d1CreateOut

    $dbId = $null
    if ($d1CreateOut -match 'database_id\s*=\s*"([0-9a-fA-F-]+)"') {
        $dbId = $Matches[1]
    } else {
        # If the database already exists, look up its UUID via `wrangler d1 list --json`
        $d1ListJson = cmd /c "`"$WranglerCmd`" d1 list --json 2>nul" | Out-String
        if ($d1ListJson -match '"uuid"\s*:\s*"([0-9a-fA-F-]+)"') {
            $dbId = $Matches[1]
        }
    }

    if ($dbId) {
        Write-Host "Updating wrangler.toml with database_id = $dbId" -ForegroundColor Green
        $toml = Get-Content wrangler.toml -Raw
        $toml = $toml -replace 'database_id\s*=\s*"[^"]+"', "database_id = `"$dbId`""
        Set-Content -Path wrangler.toml -Value $toml
    } else {
        Write-Warning "Could not automatically extract database_id; verify wrangler.toml has your D1 database_id."
    }

    Write-Host "`n=== 3. Applying D1 SQLite Schema (schema.sql) ===" -ForegroundColor Cyan
    cmd /c "`"$WranglerCmd`" d1 execute beside-licenses-db --remote --file=./schema.sql -y"

    Write-Host "`n=== 4. Uploading VENDOR_PRIVATE_KEY_SEED_HEX from .env.production.local ===" -ForegroundColor Cyan
    if (Test-Path $EnvFile) {
        $envContent = Get-Content $EnvFile
        $seedHex = $null
        for ($i = 0; $i -lt $envContent.Count; $i++) {
            $candidate = $envContent[$i].Trim()
            if ($candidate -match '^[0-9a-fA-F]{64}$' -and $envContent[$i - 1] -match 'Private Key Seed') {
                $seedHex = $candidate
                break
            }
        }
        if ($seedHex) {
            $seedHex | cmd /c "`"$WranglerCmd`" secret put VENDOR_PRIVATE_KEY_SEED_HEX"
            Write-Host "Uploaded VENDOR_PRIVATE_KEY_SEED_HEX to Cloudflare Worker secret store." -ForegroundColor Green
        } else {
            Write-Warning "Could not parse 64-char seed automatically; run: npx wrangler secret put VENDOR_PRIVATE_KEY_SEED_HEX"
        }
    } else {
        Write-Warning ".env.production.local not found at $EnvFile"
    }

    Write-Host "`n=== 5. Deploying Cloudflare Worker ===" -ForegroundColor Cyan
    cmd /c "`"$WranglerCmd`" deploy"
} finally {
    Pop-Location
}
