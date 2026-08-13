# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Start the CoClinic admin panel with its LAN server.
#
# Architecture:
#   1. `scripts/lan_server.exe` listens on port 8080 (standalone process)
#   2. `flutter run -d chrome` opens the admin panel in Chrome
#
# The web admin panel polls the standalone server via HTTP for pending
# users and approval status.  Mobile devices POST registrations to the
# same server.
#
# Usage:
#   .\scripts\run-admin.ps1

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$serverExe = Join-Path $scriptDir "lan_server.exe"
$serverDart = Join-Path $scriptDir "lan_server.dart"

Write-Host ""
Write-Host "  CoClinic Admin Panel" -ForegroundColor Cyan
Write-Host "  ───────────────────" -ForegroundColor Cyan
Write-Host ""

# ── 1. Build the server exe if missing or source is newer ───────────
# Run from scripts/ so dart resolves scripts/pubspec.yaml (zero deps,
# no native-asset hooks like webcrypto/NASM).
Push-Location $scriptDir
try {
  if (-not (Test-Path "lan_server.exe") -or
      (Get-Item "lan_server.dart").LastWriteTime -gt (Get-Item "lan_server.exe").LastWriteTime) {
    Write-Host "  Compiling lan_server.dart → lan_server.exe ..." -ForegroundColor Yellow
    & dart compile exe lan_server.dart -o lan_server.exe 2>&1
    if ($LASTEXITCODE -ne 0) {
      Write-Host "  ERROR: Compilation failed." -ForegroundColor Red
      exit 1
    }
    Write-Host "  Compiled." -ForegroundColor Green
    Write-Host ""
  }
} finally {
  Pop-Location
}

# ── 2. Start the server exe (no pub resolution, no CMake) ──────────
Write-Host "[1/2] Starting LAN server on port 8080..." -ForegroundColor Yellow
$serverProcess = Start-Process -FilePath $serverExe `
  -PassThru `
  -WindowStyle Normal

Start-Sleep -Seconds 2

if ($serverProcess.HasExited) {
  Write-Host "  ERROR: LAN server exited immediately." -ForegroundColor Red
  Write-Host "  Make sure port 8080 is not in use." -ForegroundColor Red
  exit 1
}

Write-Host "  LAN server started (PID $($serverProcess.Id))" -ForegroundColor Green
Write-Host ""

# ── 3. Start Flutter in Chrome ─────────────────────────────────────
Write-Host "[2/2] Starting Flutter web admin panel..." -ForegroundColor Yellow
Write-Host "  Press Q to stop both processes." -ForegroundColor Gray
Write-Host ""

try {
  flutter run -d chrome
} finally {
  if (-not $serverProcess.HasExited) {
    Write-Host ""
    Write-Host "Stopping LAN server..." -ForegroundColor Yellow
    Stop-Process -Id $serverProcess.Id -Force -ErrorAction SilentlyContinue
    Write-Host "Done." -ForegroundColor Green
  }
}
