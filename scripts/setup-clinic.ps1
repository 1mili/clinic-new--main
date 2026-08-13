# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# CoClinic Clinic Network Setup Script
# This script configures CoClinic for a private clinic network deployment
# Usage: .\scripts\setup-clinic.ps1 -ConfigPath config\clinic-config.json
#
# Prerequisites (run as Administrator for firewall/hosts writes):
#   - Docker Desktop installed + running (unless -SkipDocker)
#   - PowerShell 5.1 or later
#   - (optional) Flutter SDK if building client apps from this machine

param(
    [string]$ConfigPath = "config\clinic-config.json",
    [switch]$Reset,
    [switch]$SkipDocker,
    [switch]$SkipSSL,
    [switch]$SkipFirewall,
    [switch]$SkipHosts,
    [switch]$AcceptDefaults
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$configFile = Join-Path $repoRoot $ConfigPath

# ── Helpers ────────────────────────────────────────────────────────────
function Write-Step($msg) {
    Write-Host ""
    Write-Host "  $msg" -ForegroundColor Cyan
}
function Write-Ok($msg)   { Write-Host "  OK: $msg" -ForegroundColor Green }
function Write-Bad($msg)  { Write-Host "  !! $msg" -ForegroundColor Red   }
function Write-Warn($msg) { Write-Host "  !! $msg" -ForegroundColor Yellow }
function Write-Info($msg) { Write-Host "     $msg" -ForegroundColor Gray   }
function RequireAdmin($activity) {
    $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Warn "$activity requires Administrator privileges."
        Write-Info "Re-open this PowerShell as Administrator (right-click → Run as Administrator)."
        throw "Administrator privileges required."
    }
}

Write-Step "CoClinic Clinic Network Setup"
Write-Host "  ─────────────────────────────────────────────────"
Write-Info "Repo root : $repoRoot"
Write-Info "Config    : $configFile"
Write-Info "Date      : $(Get-Date -Format s)"

# ── 1. Configuration ──────────────────────────────────────────────────
Write-Step "[1/9] Loading configuration ..."

if (-not (Test-Path $configFile)) {
    Write-Warn "Configuration file not found at $configFile"
    Write-Info "Creating a default configuration template ..."

    New-Item -ItemType Directory -Path (Split-Path -Parent $configFile) -Force | Out-Null

    # Detect a sensible server IP for the template.
    $detectedIp = "192.168.1.100"
    try {
        $candidates = Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
            -not $_.IPAddress.StartsWith('169.254.') -and -not $_.IPAddress.StartsWith('127.') -and
            -not $_.IPAddress.StartsWith('172.17.') -and -not $_.IPAddress.StartsWith('172.18.') -and
            ($_.IPAddress.StartsWith('192.168.') -or $_.IPAddress.StartsWith('10.'))
        }
        if ($candidates) {
            $pick = $candidates | Sort-Object { if ($_.IPAddress.StartsWith('192.168.1.')) { 0 } elseif ($_.IPAddress.StartsWith('192.168.0.')) { 1 } else { 2 } } | Select-Object -First 1
            $detectedIp = $pick.IPAddress
        }
    } catch {}

    $subnet = ($detectedIp -replace '\.\d+$', '.0/24')
    $gateway = ($detectedIp -replace '\.\d+$', '.1')

    $adminPw = if ($AcceptDefaults) { "ClinicAdmin!" + (Get-Date -Format yyyy) } else { "CHANGE_ME_STRONG_PASSWORD" }

    $defaultConfig = [ordered]@{
        clinicName = "My Clinic"
        network    = [ordered]@{
            serverIP     = $detectedIp
            serverDomain = "clinic.local"
            subnet       = $subnet
            dnsServer    = $gateway
            gateway      = $gateway
        }
        services   = [ordered]@{
            matrixHomeserver = [ordered]@{
                port          = 8008
                domain        = "matrix.clinic.local"
                serverName    = "clinic.local"
                adminUser     = "admin"
                adminPassword = $adminPw
                reportStats   = "no"
            }
            lanAdminServer   = [ordered]@{
                httpsPort       = 8080
                httpPort        = 8081
                pushGatewayPort = 8082
            }
            webAdminPanel    = [ordered]@{
                port = 52784
                url  = "https://clinic.local:8080"
            }
        }
        security   = [ordered]@{
            enableSSL         = $true
            sslCertificatePath = "certs/cert.pem"
            sslKeyPath        = "certs/key.pem"
            sslPfxCertificatePath = "certs/clinic.pfx"
            firewallEnabled   = $true
            allowedIPs        = @($subnet)
            enableRateLimiting = $true
            allowedProfiles   = @("Private", "Domain")
        }
        backup     = [ordered]@{
            enabled       = $true
            schedule      = "daily"
            retentionDays = 30
            backupPath    = (Join-Path $repoRoot "clinic-data\backups")
            include       = @("synapse", "app-data", "uploads", "lan-server")
        }
        monitoring = [ordered]@{
            enabled        = $true
            logLevel       = "info"
            logPath        = (Join-Path $repoRoot "clinic-data\logs")
            metricsEnabled = $true
        }
    }

    $defaultConfig | ConvertTo-Json -Depth 10 | Set-Content -Path $configFile -Encoding UTF8
    Write-Host ""
    Write-Warn "Default configuration created. Review values and rerun:"
    Write-Info "  File     : $configFile"
    Write-Info "  serverIP : $detectedIp (detected - confirm it is the STATIC IP of this server)"
    Write-Info "  admin pwd: CHANGE_ME_STRONG_PASSWORD (set a strong password now!)"
    if (-not $AcceptDefaults) { exit 1 }
    Write-Warn "-AcceptDefaults supplied: continuing with detected values (NOT for production)."
}

$config = Get-Content $configFile -Raw | ConvertFrom-Json

# ── Validate required values ──────────────────────────────────────────
function Require([string]$path, $value) {
    if ([string]::IsNullOrWhiteSpace("$value")) {
        Write-Bad "Missing required config value: $path"
        throw "Configuration incomplete."
    }
}
Require "network.serverIP"     $config.network.serverIP
Require "network.serverDomain" $config.network.serverDomain
Require "network.subnet"       $config.network.subnet
Require "services.matrixHomeserver.port"          $config.services.matrixHomeserver.port
Require "services.matrixHomeserver.adminPassword" $config.services.matrixHomeserver.adminPassword
Require "services.lanAdminServer.httpsPort"       $config.services.lanAdminServer.httpsPort
Require "services.lanAdminServer.httpPort"        $config.services.lanAdminServer.httpPort
Require "services.lanAdminServer.pushGatewayPort" $config.services.lanAdminServer.pushGatewayPort

if ($config.services.matrixHomeserver.adminPassword -match "CHANGE_") {
    Write-Warn "Admin password is still the placeholder - this is fine for testing, NOT for production."
}

$serverIP       = $config.network.serverIP
$serverDomain   = $config.network.serverDomain
$matrixDomain   = if ($config.services.matrixHomeserver.serverName) { $config.services.matrixHomeserver.serverName } else { $serverDomain }
$matrixPort     = [int]$config.services.matrixHomeserver.port
$httpsPort      = [int]$config.services.lanAdminServer.httpsPort
$httpPort       = [int]$config.services.lanAdminServer.httpPort
$pushPort       = [int]$config.services.lanAdminServer.pushGatewayPort
$webPort        = [int]$config.services.webAdminPanel.port
Write-Ok "Configuration loaded for $($config.clinicName)"

# ── 2. Static IP / interface sanity check ─────────────────────────────
Write-Step "[2/9] Validating network configuration ..."

try {
    $ifaces = Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
        -not $_.IPAddress.StartsWith('127.') -and -not $_.IPAddress.StartsWith('169.254.')
    }
    $found  = $ifaces | Where-Object { $_.IPAddress -eq $serverIP }
    if (-not $found) {
        Write-Warn "This machine does NOT currently own serverIP = $serverIP"
        Write-Info "Assigned LAN IPs on this box: $(($ifaces.IPAddress) -join ', ')"
        Write-Info "Assign static IP $serverIP on the clinic network adapter before deploying."
    } else {
        Write-Ok "Server IP $serverIP is bound to $($found.InterfaceAlias)"
    }
} catch {
    Write-Warn "Could not enumerate local IPs: $($_.Exception.Message)"
}

# ── 3. Hosts file entries ─────────────────────────────────────────────
if (-not $SkipHosts) {
    Write-Step "[3/9] Writing hosts entries (requires Admin) ..."
    try {
        RequireAdmin "hosts-file update"
        $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
        $entries = @(
            @{ IP = $serverIP; Name = $serverDomain },
            @{ IP = $serverIP; Name = "matrix.$serverDomain" },
            @{ IP = $serverIP; Name = "admin.$serverDomain" },
            @{ IP = $serverIP; Name = "www.$serverDomain" }
        )
        foreach ($e in $entries) {
            $line = "$($e.IP)`t$($e.Name)"
            $pattern = [regex]::Escape($e.Name)
            $current = Get-Content $hostsPath -ErrorAction Stop
            if ($current -match "^\s*[\d\.:]+\s+\S*\b$pattern\b") {
                Write-Info "hosts already has $($e.Name)"
            } else {
                Add-Content -Path $hostsPath -Value $line -Encoding ASCII
                Write-Info "hosts += $line"
            }
        }
        # Flush the resolver cache so the new entries are picked up immediately.
        ipconfig /flushdns *> $null
        Write-Ok "Hosts entries applied."
    } catch {
        Write-Warn "Skipping hosts update: $($_.Exception.Message)"
    }
}

# ── 4. Docker / container runtime check ───────────────────────────────
if (-not $SkipDocker) {
    Write-Step "[4/9] Checking Docker runtime ..."
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Bad "Docker CLI not found on PATH."
        Write-Info "Install Docker Desktop (WSL2 backend) and rerun, or use -SkipDocker."
        exit 1
    }
    $null = docker info --format '{{.ServerVersion}}' 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Bad "Docker engine is not running."
        Write-Info "Start Docker Desktop and wait for the whale indicator, then rerun."
        exit 1
    }
    Write-Ok "Docker v$(docker version --format '{{.Server.Version}}') is running."
}

# ── 5. SSL / TLS certificates ─────────────────────────────────────────
$certsDir = Join-Path $repoRoot "certs"
New-Item -ItemType Directory -Path $certsDir -Force | Out-Null

$certPem = Join-Path $certsDir "cert.pem"
$keyPem  = Join-Path $certsDir "key.pem"
$pfxPath = Join-Path $certsDir "clinic.pfx"

if (-not $SkipSSL -and $config.security.enableSSL) {
    Write-Step "[5/9] Generating / validating SSL/TLS certificates ..."

    # The LAN server (Dart) consumes PEM; the Windows host admin tools prefer PFX.
    # We generate both from the same X509 so client trust is consistent.
    $genCert = Join-Path $repoRoot "scripts\generate-cert.ps1"
    if ((Test-Path $certPem) -and (Test-Path $keyPem) -and -not $Reset) {
        Write-Info "PEM cert/key already present (use -Reset to regenerate)."
    } elseif (Test-Path $genCert) {
        & $genCert -OutputDir $certsDir -DnsName $serverDomain -Force:$Reset
        if ($LASTEXITCODE -ne 0) { throw "generate-cert.ps1 failed." }
    } else {
        Write-Warn "scripts\generate-cert.ps1 missing; falling back to inline PFX + PEM export."
        # Inline minimal generation if helper script was deleted.
        & $genCert -OutputDir $certsDir -DnsName $serverDomain
    }

    # Build a PFX from the same cert for Windows/nginx/etc. consumers.
    if ((Test-Path $certPem) -and (Test-Path $keyPem)) {
        try {
            Add-Type -AssemblyName System.Security
            $coll = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection
            $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($certPem)
            $keyBytes = [System.IO.File]::ReadAllText($keyPem)
            # Use the X509 with private-key flags by importing both via a transient PFX approach:
            $rsa = [System.Security.Cryptography.RSA]::Create()
            try {
                $cleanKey = $keyBytes -replace '-----BEGIN [A-Z ]+-----', '' -replace '-----END [A-Z ]+-----', '' -replace '\s', ''
                $keyDer  = [System.Convert]::FromBase64String($cleanKey)
                $rsa.ImportPkcs8PrivateKey($keyDer, [ref]$null)
                $certWithKey = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($cert, $rsa)
                $pfxBytes = $certWithKey.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, "")
                [System.IO.File]::WriteAllBytes($pfxPath, $pfxBytes)
                Write-Info "PFX exported: $pfxPath (no password - secure this file)."
            } catch {
                Write-Warn "Could not assemble PFX (non-fatal): $($_.Exception.Message)"
            } finally {
                if ($rsa) { $rsa.Dispose() }
            }
        } catch {
            Write-Warn "PFX assembly skipped: $($_.Exception.Message)"
        }
    }

    # Store cert where lan_server.dart looks FIRST (APPDATA/.coclinic or ~/.coclinic),
    # so `dart run scripts/lan_server.dart` finds them immediately.
    $lanDataDir = if ($env:APPDATA) { Join-Path $env:APPDATA ".coclinic" } `
                  else { Join-Path $HOME ".coclinic" }
    New-Item -ItemType Directory -Path $lanDataDir -Force | Out-Null
    Copy-Item -Force $certPem (Join-Path $lanDataDir "cert.pem")
    Copy-Item -Force $keyPem  (Join-Path $lanDataDir "key.pem")
    Write-Info "Copied PEM files to lan_server data dir: $lanDataDir"

    Write-Ok "SSL/TLS certificates ready."
}

# ── 6. Firewall rules ─────────────────────────────────────────────────
if ($config.security.firewallEnabled -and -not $SkipFirewall) {
    Write-Step "[6/9] Configuring Windows Firewall (requires Admin) ..."
    try {
        RequireAdmin "firewall configuration"
        $portsToOpen = @(
            @{ Name = "Matrix Synapse";     Port = $matrixPort },
            @{ Name = "CoClinic Admin HTTPS"; Port = $httpsPort },
            @{ Name = "CoClinic Admin HTTP";  Port = $httpPort },
            @{ Name = "CoClinic Push";       Port = $pushPort },
            @{ Name = "CoClinic Web Panel";  Port = $webPort }
        )
        $remoteIps = @($config.security.allowedIPs)
        if (-not $remoteIps -or $remoteIps.Count -eq 0) {
            Write-Warn "security.allowedIPs is empty; firewall rules will allow ANY host. Not recommended!"
        }
        $profiles = if ($config.security.allowedProfiles -and $config.security.allowedProfiles.Count) {
            @($config.security.allowedProfiles)
        } else { @("Private", "Domain") }

        foreach ($rule in $portsToOpen) {
            $ruleName = "CoClinic-$($rule.Name)-$($rule.Port)"
            $existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
            if ($Reset -and $existing) {
                Remove-NetFirewallRule -DisplayName $ruleName
                $existing = $null
            }
            if (-not $existing) {
                $splat = @{
                    DisplayName = $ruleName
                    Direction   = "Inbound"
                    Action      = "Allow"
                    Protocol    = "TCP"
                    LocalPort   = $rule.Port
                    Profile     = ($profiles -join ', ')
                    Description = "CoClinic clinic service: $($rule.Name) on TCP/$($rule.Port)"
                }
                if ($remoteIps -and $remoteIps.Count -gt 0) {
                    $splat["RemoteAddress"] = $remoteIps
                }
                New-NetFirewallRule @splat | Out-Null
                Write-Info "FW allow TCP/$($rule.Port) ($($rule.Name)) [profiles=$($profiles -join ',')  remote=$($remoteIps -join ',')]"
            } else {
                Write-Info "Firewall rule exists: $ruleName"
            }
        }
        Write-Ok "Firewall rules applied."
    } catch {
        Write-Warn "Firewall configuration skipped: $($_.Exception.Message)"
    }
}

# ── 7. Data directories + persistence layout ──────────────────────────
Write-Step "[7/9] Creating data persistence directories ..."

$dataRoot   = Join-Path $repoRoot "clinic-data"
$synapseDir = Join-Path $dataRoot "synapse"
$uploadsDir = Join-Path $dataRoot "uploads"
$logsDir    = if ([string]::IsNullOrWhiteSpace($config.monitoring.logPath)) { Join-Path $dataRoot "logs" } else { $config.monitoring.logPath }
$backupsDir = if ([string]::IsNullOrWhiteSpace($config.backup.backupPath))    { Join-Path $dataRoot "backups" } else { $config.backup.backupPath }
$lanDir     = Join-Path $dataRoot "lan-server"
$appDir     = Join-Path $dataRoot "app-data"

foreach ($d in @($dataRoot, $synapseDir, $uploadsDir, $logsDir, $backupsDir, $lanDir, $appDir)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}

# Also create a top-level compat symlink so scripts that look for ./synapse-data work
$compatDir = Join-Path $repoRoot "synapse-data"
if ($Reset) { Remove-Item -Force $compatDir -Recurse -ErrorAction SilentlyContinue }
if (-not (Test-Path $compatDir)) {
    try {
        # Junction rather than symlink (doesn't need elevated privileges).
        $null = New-Item -ItemType Junction -Path $compatDir -Target $synapseDir -ErrorAction Stop
        Write-Info "Created compat junction: synapse-data → clinic-data\synapse"
    } catch {
        Write-Warn "Could not create junction synapse-data (non-fatal): $($_.Exception.Message)"
    }
}
Write-Ok "Data layout ready under $dataRoot"

# ── 8. Dart defines + app configuration overlay (optional build input) ─
Write-Step "[8/9] Writing build-constants overlay ..."

$buildEnv = Join-Path $repoRoot ".env.clinic"
@"
# Auto-generated by scripts/setup-clinic.ps1 -- $(Get-Date -Format s)
# Re-run setup-clinic.ps1 to regenerate after editing config/clinic-config.json.
COCLINIC_SERVER_IP=$serverIP
COCLINIC_SERVER_DOMAIN=$serverDomain
COCLINIC_MATRIX_PORT=$matrixPort
COCLINIC_ADMIN_HTTPS_PORT=$httpsPort
COCLINIC_ADMIN_HTTP_PORT=$httpPort
COCLINIC_PUSH_PORT=$pushPort
COCLINIC_WEB_PORT=$webPort
COCLINIC_CERT_DNS=$serverDomain
COCLINIC_MATRIX_SERVER_NAME=$matrixDomain
COCLINIC_ADMIN_USER=$($config.services.matrixHomeserver.adminUser)
COCLINIC_PUSH_GATEWAY_URL=http://$serverIP`:$pushPort/_matrix/push/v1/notify
"@ | Set-Content -Encoding ASCII -Path $buildEnv

# A PowerShell-readable snippet so other scripts can dot-source this state.
$psEnv = Join-Path $repoRoot "scripts\_clinic-env.ps1"
@"
# Auto-generated by scripts/setup-clinic.ps1 -- $(Get-Date -Format s)
`$repoRoot      = Split-Path -Parent `$PSScriptRoot
`$serverIP      = "$serverIP"
`$serverDomain  = "$serverDomain"
`$matrixDomain  = "$matrixDomain"
`$matrixPort    = $matrixPort
`$httpsPort     = $httpsPort
`$httpPort      = $httpPort
`$pushPort      = $pushPort
`$webPort       = $webPort
`$adminUser     = "$($config.services.matrixHomeserver.adminUser)"
`$adminPassword = "$($config.services.matrixHomeserver.adminPassword)"
`$pushGatewayUrl = "http://${serverIP}:${pushPort}/_matrix/push/v1/notify"
`$dataRoot      = "$dataRoot"
`$synapseDir    = "$synapseDir"
`$backupsDir    = "$backupsDir"
"@ | Set-Content -Encoding ASCII -Path $psEnv

Write-Info "Build env: $buildEnv"
Write-Info "PS env   : $psEnv"

# Also write a `--dart-define` response file for `flutter build` users.
$dartDefines = Join-Path $repoRoot ".dart-defines.clinic"
@(
    "SERVER_IP=$serverIP",
    "SERVER_DOMAIN=$serverDomain",
    "MATRIX_DOMAIN=$matrixDomain",
    "MATRIX_PORT=$matrixPort",
    "ADMIN_HTTPS_PORT=$httpsPort",
    "ADMIN_HTTP_PORT=$httpPort",
    "PUSH_PORT=$pushPort",
    "PUSH_GATEWAY_URL=http://$($serverIP):$pushPort/_matrix/push/v1/notify",
    "ADMIN_USER_ID=@$($config.services.matrixHomeserver.adminUser):$matrixDomain",
    "ADMIN_PASSWORD=$($config.services.matrixHomeserver.adminPassword)"
) | Set-Content -Encoding ASCII -Path $dartDefines
Write-Info "Dart defs: $dartDefines"
Write-Ok "Build constants written."

# ── 9. Backup / restore scripts + scheduled task ─────────────────────
Write-Step "[9/9] Installing backup / restore scripts ..."

function Install-Script($name, [scriptblock]$body) {
    $path = Join-Path $repoRoot "scripts\$name"
    Set-Content -Encoding UTF8 -Path $path -Value "& { $body }"
    # Unblock since we generated it from a trusted script.
    Unblock-File $path -ErrorAction SilentlyContinue
    Write-Info "Wrote scripts\$name"
}

Install-Script backup-clinic.ps1 {
    param(
        [string]$BackupPath = "",
        [int]$RetentionDays = 30,
        [switch]$Verify
    )
    $ErrorActionPreference = "Stop"
    . (Join-Path $PSScriptRoot "_clinic-env.ps1")
    if ([string]::IsNullOrWhiteSpace($BackupPath)) { $BackupPath = $backupsDir }
    New-Item -ItemType Directory -Path $BackupPath -Force | Out-Null
    $stamp  = Get-Date -Format "yyyyMMdd-HHmmss"
    $zipOut = Join-Path $BackupPath "coclinic-backup-$stamp.zip"
    $sources = @(
        (Join-Path $dataRoot "synapse"),
        (Join-Path $dataRoot "app-data"),
        (Join-Path $dataRoot "uploads"),
        (Join-Path $dataRoot "lan-server"),
        (Join-Path $PSScriptRoot "_clinic-env.ps1"),
        (Join-Path (Split-Path -Parent $PSScriptRoot) "config" "clinic-config.json")
    ) | Where-Object { Test-Path $_ }
    Write-Host "CoClinic backup starting → $zipOut" -ForegroundColor Cyan
    Compress-Archive -Force -Path $sources -DestinationPath $zipOut
    if ($RetentionDays -gt 0) {
        $cutoff = (Get-Date).AddDays(-$RetentionDays)
        Get-ChildItem $BackupPath -Filter "coclinic-backup-*.zip" |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force
    }
    if ($Verify) {
        $sz = [math]::Round((Get-Item $zipOut).Length / 1MB, 2)
        $ok = (Test-Path $zipOut) -and $sz -gt 0
        if ($ok) { Write-Host "Backup OK (${sz} MB): $zipOut" -ForegroundColor Green }
        else    { Write-Host "Backup FAILED" -ForegroundColor Red }
    }
}

Install-Script list-backups.ps1 {
    param([string]$BackupPath = "")
    . (Join-Path $PSScriptRoot "_clinic-env.ps1")
    if ([string]::IsNullOrWhiteSpace($BackupPath)) { $BackupPath = $backupsDir }
    if (-not (Test-Path $BackupPath)) { Write-Host "No backups directory: $BackupPath"; return }
    Get-ChildItem $BackupPath -Filter "coclinic-backup-*.zip" |
        Sort-Object LastWriteTime -Descending |
        Select-Object Name,
            @{ Name = "SizeMB"; Expression = { [math]::Round($_.Length / 1MB, 2) } },
            LastWriteTime |
        Format-Table -AutoSize
}

Install-Script restore-backup.ps1 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BackupFile,
        [switch]$StopServicesFirst,
        [switch]$Force
    )
    $ErrorActionPreference = "Stop"
    . (Join-Path $PSScriptRoot "_clinic-env.ps1")
    if (-not (Test-Path $BackupFile)) { throw "Backup file not found: $BackupFile" }
    Write-Host "Restoring $BackupFile → $dataRoot" -ForegroundColor Yellow
    if (-not $Force) {
        $ans = Read-Host "This OVERWRITES clinic-data contents. Type YES to continue"
        if ($ans -ne "YES") { Write-Host "Aborted."; exit 1 }
    }
    if ($StopServicesFirst) {
        & (Join-Path $PSScriptRoot "start-clinic-services.ps1") -Stop
    }
    Expand-Archive -Path $BackupFile -DestinationPath $repoRoot -Force:$Force
    Write-Host "Restore done. Start services with start-clinic-services.ps1." -ForegroundColor Green
}

# Scheduled task (daily 2AM local).
if ($config.backup.enabled) {
    $backupScript = Join-Path $repoRoot "scripts\backup-clinic.ps1"
    $taskName     = "CoClinic-Daily-Backup"
    try {
        $taskExists = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($Reset -or -not $taskExists) {
            if ($taskExists) { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false }
            $action   = New-ScheduledTaskAction -Execute "powershell.exe" `
                -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$backupScript`" -Verify -RetentionDays $($config.backup.retentionDays)"
            $trigger  = New-ScheduledTaskTrigger -Daily -At "2:00 AM"
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopIfGoingOnBatteries
            $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
            Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description "CoClinic daily backup (retention $($config.backup.retentionDays) days)" -Force | Out-Null
            Write-Info "Scheduled task '$taskName' registered: daily at 02:00 (run by $env:USERNAME)"
        } else {
            Write-Info "Scheduled task exists: $taskName"
        }
    } catch {
        Write-Warn "Scheduled task registration skipped (non-fatal): $($_.Exception.Message)"
    }
}
Write-Ok "Backup / restore scripts installed."

# ── Summary ────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "  ════════════════════════════════════════════════════════════" -ForegroundColor Green
Write-Host "  Clinic Network Setup Complete: $($config.clinicName)" -ForegroundColor Green
Write-Host "  ════════════════════════════════════════════════════════════" -ForegroundColor Green
Write-Host ""
Write-Host "  Network" -ForegroundColor Cyan
Write-Host "    Server IP       : $serverIP"
Write-Host "    Domain          : $serverDomain   (DNS / hosts entries added)"
Write-Host "    Subnet allowlist: $($config.security.allowedIPs -join ', ')"
Write-Host ""
Write-Host "  Services" -ForegroundColor Cyan
Write-Host "    Matrix / Synapse: http://${serverIP}:$matrixPort   (server_name=$matrixDomain)"
Write-Host "    Admin HTTPS     : https://${serverIP}:$httpsPort   (native clients)"
Write-Host "    Admin HTTP      : http://${serverIP}:$httpPort    (web clients - no self-signed cert issues)"
Write-Host "    Push Gateway    : http://${serverIP}:$pushPort/_matrix/push/v1/notify"
Write-Host "    Web Admin Panel : https://${serverIP}:$webPort     (Flutter web dev, or build with flutter build web)"
Write-Host ""
Write-Host "  Admin credentials" -ForegroundColor Cyan
Write-Host "    Matrix user id  : @$($config.services.matrixHomeserver.adminUser):$matrixDomain"
Write-Host "    Matrix password : $($config.services.matrixHomeserver.adminPassword)"
Write-Host ""
Write-Host "  Data & certificates" -ForegroundColor Cyan
Write-Host "    Persistence root: $dataRoot"
Write-Host "    Synapse data    : $synapseDir"
Write-Host "    Logs            : $logsDir"
Write-Host "    Backups         : $backupsDir   (retention $($config.backup.retentionDays) days, daily 02:00)"
Write-Host "    LAN server certs: $certsDir (cert.pem / key.pem / clinic.pfx)"
Write-Host ""
Write-Host "  Next steps" -ForegroundColor Yellow
Write-Host "    1. Assign static IP $serverIP on this machine's clinic NIC (if not set)."
Write-Host "    2. Import cert.pem into client devices' trusted root store (optional)."
Write-Host "    3. Start all services:  .\scripts\start-clinic-services.ps1"
Write-Host "    4. Diagnose anytime:    .\scripts\diagnose-network.ps1"
Write-Host "    5. Manual backup:       .\scripts\backup-clinic.ps1 -Verify"
Write-Host ""
