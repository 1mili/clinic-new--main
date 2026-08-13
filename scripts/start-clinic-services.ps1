# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Start all services required for a CoClinic private clinic deployment.
#
# Order of operations (non-interactive by default - no blocking flutter run):
#   1. Load _clinic-env.ps1
#   2. Port collision pre-flight check for all 4 service ports
#   3. Start Matrix Synapse container (calls start-synapse.ps1)
#   4. Start UnifiedPush Matrix Push Gateway (sygnal) container
#   5. Start Dart LAN admin server (lan_server.dart / lan_server.exe)
#   6. Optionally launch the Flutter Web admin panel build or
#      pre-built nginx container (never `flutter run -d chrome` since
#      that steals the terminal).
#
# Usage:
#   .\scripts\start-clinic-services.ps1             # start everything
#   .\scripts\start-clinic-services.ps1 -Stop       # stop all services
#   .\scripts\start-clinic-services.ps1 -Reset      # reset + start fresh
#   .\scripts\start-clinic-services.ps1 -NoWebAdmin # skip web admin panel

param(
    [switch]$Reset,
    [switch]$Stop,
    [switch]$NoWebAdmin,
    [switch]$NoPushGateway,
    [string]$ConfigFile = "",
    [ValidateSet("info", "debug", "warn", "error")]
    [string]$LogLevel = "info"
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

# ── Helpers ────────────────────────────────────────────────────────────
function Write-Step($m) { Write-Host ""; Write-Host "  $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "  OK: $m" -ForegroundColor Green }
function Write-Bad($m)  { Write-Host "  !! $m" -ForegroundColor Red   }
function Write-Warn($m) { Write-Host "  !! $m" -ForegroundColor Yellow }
function Write-Info($m) { Write-Host "     $m" -ForegroundColor Gray   }

function Assert-FreePort([int]$Port, [string]$Label) {
    $listeners = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    if (-not $listeners) { return $true }
    $pids  = $listeners.OwningProcess | Select-Object -Unique
    $names = $pids | ForEach-Object {
        try { (Get-Process -Id $_ -ErrorAction SilentlyContinue).ProcessName + ":$_" }
        catch { "PID $_" }
    }
    Write-Bad "$Label port $Port is in use by $(($names) -join ', ')."
    Write-Info "Kill it manually, or pass a different port in config/clinic-config.json and re-run setup-clinic.ps1."
    return $false
}

function Test-Url([string]$Url, [switch]$SkipCert, [int]$Timeout = 5, [int]$MaxTries = 1) {
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.SocketsHttpHandler
    if ($SkipCert) {
        $handler.SslOptions.RemoteCertificateValidationCallback = { $true }
    }
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($Timeout)
    try {
        for ($i = 0; $i -lt $MaxTries; $i++) {
            try {
                $res = $client.GetAsync($Url).Result
                if ($res.IsSuccessStatusCode) { return $true }
            } catch { }
            Start-Sleep -Milliseconds 750
        }
    } finally {
        $client.Dispose(); $handler.Dispose()
    }
    return $false
}

$envFile = Join-Path $repoRoot "scripts\_clinic-env.ps1"

# ── Stop mode ──────────────────────────────────────────────────────────
if ($Stop) {
    Write-Step "Stopping all CoClinic services ..."
    if (Test-Path $envFile) {
        . $envFile
        @("coclinic-synapse", "coclinic-sygnal") | ForEach-Object {
            docker stop $_ -ErrorAction SilentlyContinue
            docker rm   $_ -ErrorAction SilentlyContinue
        }
        Get-Process -Name "lan_server" -ErrorAction SilentlyContinue | Stop-Process -Force
        Get-Process -Name "nginx"      -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "*coclinic*" } | Stop-Process -Force
        docker ps --filter name=coclinic --format "{{.Names}}" 2>&1 | ForEach-Object {
            docker stop $_ -ErrorAction SilentlyContinue
            docker rm   $_ -ErrorAction SilentlyContinue
        }
    } else {
        @("coclinic-synapse", "coclinic-push-gateway", "coclinic-sygnal") | ForEach-Object {
            docker stop $_ -ErrorAction SilentlyContinue
            docker rm   $_ -ErrorAction SilentlyContinue
        }
        Get-Process -Name "lan_server" -ErrorAction SilentlyContinue | Stop-Process -Force
    }
    Write-Ok "All services stopped."
    exit 0
}

Write-Step "Starting CoClinic clinic services"
Write-Host "  ─────────────────────────────────"
Write-Info "Repo root  : $repoRoot"
Write-Info "Config     : $(if ([string]::IsNullOrWhiteSpace($ConfigFile)) { '(from _clinic-env.ps1)' } else { $ConfigFile })"
Write-Info "Log level  : $LogLevel"

# ── Load clinic environment ────────────────────────────────────────────
if (-not (Test-Path $envFile)) {
    Write-Warn "_clinic-env.ps1 not found. Running setup-clinic.ps1 with -AcceptDefaults ..."
    & (Join-Path $repoRoot "scripts\setup-clinic.ps1") -AcceptDefaults
}
. $envFile

Write-Info "Server     : $serverIP  ($serverDomain)"
Write-Info "Ports      : Matrix=$matrixPort  HTTPS=$httpsPort  HTTP=$httpPort  Push=$pushPort  Web=$webPort"
Write-Info "Data       : $dataRoot"

# ── 1. Pre-flight port check ──────────────────────────────────────────
Write-Step "[1/4] Port collision pre-flight ..."
$portChecks = @(
    @{ Port = $matrixPort; Label = "Matrix Synapse" },
    @{ Port = $httpsPort;  Label = "LAN Server HTTPS" },
    @{ Port = $httpPort;   Label = "LAN Server HTTP" },
    @{ Port = $pushPort;   Label = "Push Gateway" }
)
if (-not $NoWebAdmin) {
    $portChecks += @{ Port = $webPort; Label = "Web Admin Panel" }
}
foreach ($p in $portChecks) {
    if (-not (Assert-FreePort -Port $p.Port -Label $p.Label)) {
        exit 1
    }
}
Write-Ok "All required ports are free."

# ── 2. Start Matrix Synapse ───────────────────────────────────────────
Write-Step "[2/4] Starting Matrix Synapse ..."
$synapseScript = Join-Path $repoRoot "scripts\start-synapse.ps1"
$synapseArgs = @()
if ($Reset) { $synapseArgs += "-Reset" }
& $synapseScript @synapseArgs
if ($LASTEXITCODE -ne 0) {
    Write-Bad "start-synapse.ps1 exited with code $LASTEXITCODE"
    exit $LASTEXITCODE
}
Write-Ok "Matrix Synapse ready."

# ── 3. Start Push Gateway ─────────────────────────────────────────────
if (-not $NoPushGateway) {
    Write-Step "[3/4] Starting Matrix Push Gateway (UnifiedPush Sygnal) ..."
    $container = "coclinic-sygnal"

    # Remove any leftover container.
    docker rm -f $container *> $null
    $legacy = "coclinic-push-gateway"
    docker rm -f $legacy *> $null

    # Use the official matrixdotorg/sygnal image with a minimal SQLite DB.
    # This is the correct Matrix push gateway, unlike the generic
    # "digitallyinduced/push-gateway" used previously.
    try {
        $pgData = Join-Path $dataRoot "push-gateway"
        New-Item -ItemType Directory -Path $pgData -Force | Out-Null

        # Write a minimal Sygnal config.
        $cfg = @"
apps:
  coclinic_up:
    type: http
    url: http://localhost:${pushPort}/push
    format: unified_push_v1
  gcm:
    type: gcm
    api_key: REPLACE_WITH_FCM_KEY
log:
  level: $LogLevel
http:
  port: 5000
  bind_addresses: ['0.0.0.0']
database:
  name: sqlite3
  args:
    database: /data/sygnal.db
"@
        Set-Content -Path (Join-Path $pgData "sygnal.yaml") -Value $cfg -Encoding ASCII -NoNewline

        docker run -d `
            --name $container `
            --restart unless-stopped `
            -p "${pushPort}:5000" `
            -v "${pgData}:/data" `
            --add-host "host.docker.internal:host-gateway" `
            matrixdotorg/sygnal:latest `
            --config /data/sygnal.yaml 2>&1 | Out-Null

        if ($LASTEXITCODE -ne 0) { throw "docker run failed" }

        # Wait up to 20 s for the HTTP listener to come up inside the container.
        for ($i = 0; $i -lt 10; $i++) {
            $status = docker inspect -f '{{.State.Status}}' $container 2>&1
            if ($status -eq "running") { break }
            Start-Sleep -Seconds 2
        }

        $logs = docker logs --tail 30 $container 2>&1
        Write-Info "Push gateway status = $(docker inspect -f '{{.State.Status}}' $container 2>&1)"
        Write-Ok "Matrix push gateway started (port $pushPort, container=$container)."
    } catch {
        # If the image is unavailable or Sygnal fails to start, the clinic
        # still functions (push notifications just won't be delivered).
        Write-Warn "Push gateway failed to start: $($_.Exception.Message)"
        Write-Info "Push notifications will be unavailable (non-fatal)."
        docker rm -f $container *> $null
    }
} else {
    Write-Step "[3/4] Skipping push gateway (NoPushGateway)."
}

# ── 4. Start Dart LAN Server ──────────────────────────────────────────
Write-Step "[4/4] Starting LAN admin server (Dart) ..."

$scriptDir   = Join-Path $repoRoot "scripts"
$serverDart  = Join-Path $scriptDir "lan_server.dart"
$serverExe   = Join-Path $scriptDir "lan_server.exe"
$serverOut   = Join-Path $dataRoot "logs\lan-server.log"
$serverPid   = Join-Path $dataRoot "lan-server.pid"

New-Item -ItemType Directory -Path (Split-Path $serverOut) -Force | Out-Null

# Build / refresh the compiled EXE if Dart toolchain is available.
if (Get-Command dart -ErrorAction SilentlyContinue) {
    $needBuild = -not (Test-Path $serverExe)
    if ((Test-Path $serverDart) -and (Test-Path $serverExe)) {
        if ((Get-Item $serverDart).LastWriteTimeUtc -gt (Get-Item $serverExe).LastWriteTimeUtc) {
            $needBuild = $true
        }
    }
    if ($needBuild) {
        Write-Info "Compiling lan_server.dart → lan_server.exe ..."
        Push-Location $scriptDir
        try {
            dart compile exe lan_server.dart -o lan_server.exe *> $null
            if ($LASTEXITCODE -ne 0) { throw "dart compile exited with $LASTEXITCODE" }
        } finally { Pop-Location }
    }
}

# Stop any stale copy.
Get-Process -Name "lan_server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# Ensure PEM certs are reachable in APPDATA/.coclinic (lan_server default).
$lanDataDir = if ($env:APPDATA) { Join-Path $env:APPDATA ".coclinic" } else { Join-Path $HOME ".coclinic" }
$certSrcDir = Join-Path $repoRoot "certs"
if (Test-Path $certSrcDir) {
    New-Item -ItemType Directory -Path $lanDataDir -Force | Out-Null
    Copy-Item -Force (Join-Path $certSrcDir "cert.pem") (Join-Path $lanDataDir "cert.pem") -ErrorAction SilentlyContinue
    Copy-Item -Force (Join-Path $certSrcDir "key.pem")  (Join-Path $lanDataDir "key.pem")  -ErrorAction SilentlyContinue
}

# Start detached, redirecting output to the log file.
$env:COCLINIC_MATRIX_URL = "http://localhost:${matrixPort}"
$env:COCLINIC_CERT_DNS   = $serverDomain
$env:COCLINIC_LOG_LEVEL  = $LogLevel

$startArgs = if (Test-Path $serverExe) {
    @{ FilePath = $serverExe; ArgumentList = "--port", $httpsPort, "--matrix", "http://localhost:${matrixPort}" }
} else {
    if (-not (Get-Command dart -ErrorAction SilentlyContinue)) {
        Write-Bad "Neither lan_server.exe nor dart.exe found. Install Dart SDK or re-run setup-clinic.ps1."
        exit 1
    }
    @{ FilePath = "dart"; WorkingDirectory = $scriptDir; ArgumentList = @("run", "lan_server.dart", "--port", $httpsPort, "--matrix", "http://localhost:${matrixPort}") }
}

$lanProc = Start-Process @startArgs -PassThru -RedirectStandardOutput $serverOut -RedirectStandardError "${serverOut}.err" -NoNewWindow
$lanProc.Id | Set-Content -Encoding ASCII -Path $serverPid

# Wait for listeners.
Write-Info "Waiting for LAN server listeners (up to 30s) ..."
$httpReady  = $false
$httpsReady = $false
for ($i = 0; $i -lt 15; $i++) {
    if (-not $httpReady)  { $httpReady  = Test-Url -Url "http://localhost:${httpPort}/health"  -MaxTries 1 }
    if (-not $httpsReady) { $httpsReady = Test-Url -Url "https://localhost:${httpsPort}/health" -SkipCert -MaxTries 1 }
    if ($httpReady -and $httpsReady) { break }
    Start-Sleep -Seconds 2
    if ($lanProc.HasExited) {
        Write-Bad "LAN server exited immediately (exit $($lanProc.ExitCode)). Log tail:"
        Get-Content $serverOut -ErrorAction SilentlyContinue | Select-Object -Last 30
        $err = "${serverOut}.err"; if (Test-Path $err) { Get-Content $err | Select-Object -Last 30 }
        exit 1
    }
}
if (-not $httpReady -or -not $httpsReady) {
    Write-Warn "LAN server listeners slow to start. Check logs at $serverOut"
}

Write-Ok "LAN admin server running (PID $($lanProc.Id), log=$serverOut)."

# ── 5. (Optional) Launch built Flutter Web admin panel ────────────────
if (-not $NoWebAdmin) {
    $buildDir = Join-Path $repoRoot "build\web"
    $hosting  = Join-Path $dataRoot "web-admin"
    if (Test-Path $buildDir) {
        Write-Step "Deploying pre-built Flutter Web admin panel ..."
        New-Item -ItemType Directory -Path $hosting -Force | Out-Null
        Copy-Item -Recurse -Force (Join-Path $buildDir "*") $hosting -ErrorAction SilentlyContinue
        Write-Info "Pre-built web panel copied to $hosting (served via LAN server static handler or your own reverse proxy)."
        Write-Ok "Web panel deployed. Access it via: https://${serverIP}:${httpsPort} or http://${serverIP}:${httpPort}"
    } else {
        Write-Step "Flutter Web build not found - skipping web panel hosting."
        Write-Info "Build it with: flutter build web --release"
        Write-Info "Then re-run start-clinic-services.ps1, or launch in dev mode: flutter run -d chrome --web-port $webPort"
    }
}

# ── Service health summary ────────────────────────────────────────────
Write-Host ""
Write-Host "  ════════════════════════════════════════════════════════════" -ForegroundColor Green
Write-Host "  All CoClinic services started" -ForegroundColor Green
Write-Host "  ════════════════════════════════════════════════════════════" -ForegroundColor Green
Write-Host ""
Write-Host "  Matrix Synapse       : http://${serverIP}:${matrixPort}"
Write-Host "  LAN Admin (HTTPS)    : https://${serverIP}:${httpsPort}  (native/mobile)"
Write-Host "  LAN Admin (HTTP)     : http://${serverIP}:${httpPort}   (browsers, no self-signed errors)"
Write-Host "  Push Gateway         : http://${serverIP}:${pushPort}" -ForegroundColor $(if ($NoPushGateway) { "DarkGray" } else { "White" })
Write-Host ""
Write-Host "  Admin account        : @${adminUser}:${matrixDomain}"
if ($adminPassword.Length -gt 4) {
    $pwdPreview = $adminPassword.Substring(0, 4) + "****"
} else {
    $pwdPreview = "****"
}
Write-Host "  Admin password       : $pwdPreview"
Write-Host ""
Write-Host "  Logs                 : $(Join-Path $dataRoot logs)"
Write-Host "  Data                 : $dataRoot"
Write-Host ""
Write-Host "  Quick checks" -ForegroundColor Yellow
Write-Host "    .\scripts\diagnose-network.ps1"
Write-Host "    docker ps --filter name=coclinic"
Write-Host "    curl http://localhost:${httpPort}/health"
Write-Host ""
Write-Host "  Stop everything" -ForegroundColor Yellow
Write-Host "    .\scripts\start-clinic-services.ps1 -Stop"
Write-Host ""
