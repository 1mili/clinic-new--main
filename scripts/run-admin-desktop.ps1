# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Run the CoClinic admin panel as a native Windows desktop app.
#
# WHY: Flutter Web cannot host an HTTP server (dart:io HttpServer.bind
# fails in the browser sandbox).  The LAN server on port 8080 requires
# a native desktop build so mobile devices on the same network can
# POST registrations and poll approval status.
#
# Usage:
#   .\scripts\run-admin-desktop.ps1          # debug mode
#   .\scripts\run-admin-desktop.ps1 -Release  # release build

param(
  [switch]$Release
)

$ErrorActionPreference = 'Stop'

Write-Host "CoClinic Admin Panel -- Desktop Mode" -ForegroundColor Cyan
Write-Host ""

# Ensure Windows desktop support is enabled.
flutter config --enable-windows-desktop

if ($Release) {
  Write-Host "Building Windows release..." -ForegroundColor Yellow
  flutter build windows --release

  $exe = Get-ChildItem -Path "build\windows\x64\runner\Release" -Filter "coclinic.exe" -ErrorAction SilentlyContinue
  if (-not $exe) {
    Write-Host "ERROR: Build failed or executable not found." -ForegroundColor Red
    exit 1
  }

  Write-Host "Starting CoClinic (release)..." -ForegroundColor Green
  Start-Process -FilePath $exe.FullName
} else {
  Write-Host "Starting CoClinic (debug) on Windows desktop..." -ForegroundColor Green
  Write-Host "The LAN server will listen on port 8080." -ForegroundColor Gray
  Write-Host "Press Q to quit." -ForegroundColor Gray
  Write-Host ""
  flutter run -d windows
}
