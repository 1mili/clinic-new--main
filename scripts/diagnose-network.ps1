# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# CoClinic Network Diagnostics Script
# Runs comprehensive network and service diagnostics for troubleshooting.
# Usage: .\scripts\diagnose-network.ps1
#        .\scripts\diagnose-network.ps1 -JsonOutput -OutFile report.json

param(
    [switch]$JsonOutput,
    [string]$OutFile = "",
    [int]$ConnectivityTimeoutSec = 3
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$envFile  = Join-Path $repoRoot "scripts\_clinic-env.ps1"

# ── Helpers ────────────────────────────────────────────────────────────
$script:Report = [ordered]@{ generatedAt = (Get-Date -Format s); checks = [ordered]@{} }
function Mark([string]$Name, [bool]$Pass, [string]$Detail = "", [hashtable]$Extra = $null) {
    $entry = [ordered]@{ pass = $Pass; detail = $Detail }
    if ($Extra) { $entry["extra"] = $Extra }
    $script:Report.checks[$Name] = $entry
    if (-not $JsonOutput) {
        $color  = if ($Pass) { "Green"  } else { "Red"   }
        $symbol = if ($Pass) { "PASS"   } else { "FAIL"  }
        Write-Host "  [" -NoNewline
        Write-Host $symbol -ForegroundColor $color -NoNewline
        Write-Host "] $Name" -NoNewline
        if ($Detail) { Write-Host "   -- $Detail" -ForegroundColor DarkGray } else { Write-Host "" }
    }
}
function Info([string]$m) { if (-not $JsonOutput) { Write-Host "     · $m" -ForegroundColor Gray } }
function H1([string]$m) {
    if ($JsonOutput) { return }
    $line = "=" * 72
    Write-Host ""
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
}
function Test-TcpPort([string]$Target, [int]$Port, [int]$TimeoutMs = 1500) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $a = $c.BeginConnect($Target, $Port, $null, $null)
        if ($a.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $c.EndConnect($a) | Out-Null; $c.Close(); return $true
        }
        $c.Close()
    } catch {}
    return $false
}
function Test-Http([string]$Url, [switch]$SkipTls, [int]$TimeoutSec = 5) {
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.SocketsHttpHandler
    if ($SkipTls) { $handler.SslOptions.RemoteCertificateValidationCallback = { $true } }
    $client  = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    try {
        $res = $client.GetAsync($Url).Result
        return [int]$res.StatusCode
    } catch { return 0 } finally { $client.Dispose(); $handler.Dispose() }
}
function Resolve-Host([string]$Name) {
    try {
        $ips = [System.Net.Dns]::GetHostAddresses($Name) | Where-Object { $_.AddressFamily -eq "InterNetwork" }
        return @($ips.IPAddressToString)
    } catch { return @() }
}

# ── Load shared clinic environment ─────────────────────────────────────
if (Test-Path $envFile) {
    . $envFile
    $ServerIP     = $serverIP
    $ServerDomain = $serverDomain
    $MatrixPort   = [int]$matrixPort
    $HttpsPort    = [int]$httpsPort
    $HttpPort     = [int]$httpPort
    $PushPort     = [int]$pushPort
    $WebPort      = [int]$webPort
    $DataDir      = $dataRoot
    $SynDir       = $synapseDir
    $BackDir      = $backupsDir
} else {
    # Auto-detect a sensible default when _clinic-env.ps1 is missing
    # (so diagnose-network still works before setup-clinic is first run).
    $ServerIP     = "127.0.0.1"
    try {
        $candidates = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
            (-not $_.IPAddress.StartsWith('127.')) -and
            (-not $_.IPAddress.StartsWith('169.254.')) -and
            (-not $_.IPAddress.StartsWith('172.17.')) -and
            (-not $_.IPAddress.StartsWith('172.18.')) -and
            ($_.IPAddress.StartsWith('192.168.') -or $_.IPAddress.StartsWith('10.') -or
             ($_.IPAddress.StartsWith('172.') -and [int](($_.IPAddress -split '\.')[1]) -ge 16 -and [int](($_.IPAddress -split '\.')[1]) -le 31))
        }
        if ($candidates) {
            $pick = $candidates | Sort-Object {
                if ($_.IPAddress.StartsWith('192.168.1.')) { 0 }
                elseif ($_.IPAddress.StartsWith('192.168.0.')) { 1 }
                elseif ($_.IPAddress.StartsWith('192.168.')) { 2 }
                elseif ($_.IPAddress.StartsWith('10.')) { 3 }
                else { 4 }
            } | Select-Object -First 1
            $ServerIP = $pick.IPAddress
        }
    } catch {}
    $ServerDomain = "clinic.local"
    $MatrixPort   = 8008
    $HttpsPort    = 8080
    $HttpPort     = 8081
    $PushPort     = 8082
    $WebPort      = 52784
    $DataDir      = Join-Path $repoRoot "clinic-data"
    $SynDir       = Join-Path $DataDir "synapse"
    $BackDir      = Join-Path $DataDir "backups"
}
$ConfigFile = Join-Path $repoRoot "config\clinic-config.json"

H1 "CoClinic Clinic Diagnostics  ($(Get-Date -Format 'F'))"

# ── 1. System information ─────────────────────────────────────────────
H1 "1. Host environment"
Info "Computer        : $env:COMPUTERNAME"
Info "User            : $env:USERDOMAIN\$env:USERNAME"
Info "OS              : $((Get-CimInstance Win32_OperatingSystem).Caption)"
Info "PowerShell      : $($PSVersionTable.PSVersion)"
Info "Repo            : $repoRoot"
try {
    $drive = ($repoRoot -split ':\\')[0] + ':'
    $drv   = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'"
    if (-not $drv) { $drv = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" }
    $freeGB = [math]::Round($drv.FreeSpace / 1GB, 2)
    $totGB  = [math]::Round($drv.Size / 1GB, 2)
    $pct    = [math]::Round((($drv.Size - $drv.FreeSpace) / $drv.Size) * 100, 1)
    Mark "Disk space >5 GB free" ($freeGB -gt 5) "$freeGB GB free of $totGB GB ($pct% used)"
} catch { Mark "Disk space check" $false "could not query drives: $($_.Exception.Message)" }

# ── 2. Network interfaces ─────────────────────────────────────────────
H1 "2. Network interfaces"
$foundStatic = $false
foreach ($iface in Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object Status -eq "Up") {
    $ips  = Get-NetIPAddress -InterfaceAlias $iface.InterfaceAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
    if (-not $ips) { continue }
    foreach ($ip in $ips) {
        if ($ip.IPAddress -eq $ServerIP) { $foundStatic = $true }
        Info ("{0,-14} {1,-18} /{2}  ({3})" -f $ip.IPAddress, $iface.InterfaceAlias, $ip.PrefixLength, $iface.LinkSpeed)
    }
}
Mark "Configured server IP assigned to host" $foundStatic "expected $ServerIP"

# DNS / gateway per interface
try {
    $dnsAll = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.ServerAddresses.Count -gt 0 } |
        Select-Object -First 3
    foreach ($d in $dnsAll) {
        Info "DNS on $($d.InterfaceAlias) : $($d.ServerAddresses -join ', ')"
    }
} catch {}

# ── 3. Configuration files ────────────────────────────────────────────
H1 "3. Configuration"
Mark "clinic-config.json present" (Test-Path $ConfigFile) $ConfigFile
Mark "_clinic-env.ps1 present"   (Test-Path $envFile)     $envFile
if (Test-Path $ConfigFile) {
    try {
        $cfg = Get-Content $ConfigFile -Raw | ConvertFrom-Json
        Mark "config parses" $true
        Mark "admin password != placeholder" ($cfg.services.matrixHomeserver.adminPassword -notmatch "CHANGE_")
    } catch { Mark "config parses" $false $_.Exception.Message }
}

# ── 4. Docker runtime ─────────────────────────────────────────────────
H1 "4. Docker & containers"
$dockerOk = $false
try {
    $v = docker version --format '{{.Server.Version}}' 2>&1
    if ($LASTEXITCODE -eq 0) {
        $dockerOk = $true
        Mark "Docker engine running" $true "version $v"
    } else { Mark "Docker engine running" $false }
} catch { Mark "Docker engine running" $false }

$cList = @("coclinic-synapse", "coclinic-sygnal", "coclinic-push-gateway")
foreach ($c in $cList) {
    $line = docker ps -a --filter "name=^/${c}`$" --format "{{.Status}}|{{.Names}}" 2>&1
    if ($line) {
        $parts = $line -split '\|'
        $running = $parts[0] -match "^Up "
        Mark "Container $c" $running $parts[0]
    } else { Mark "Container $c" $false "not found" }
}

# ── 5. TCP port reachability ───────────────────────────────────────────
H1 "5. TCP port reachability (from localhost to configured server IP)"
$ports = @(
    @{ label = "Matrix Synapse";      port = $MatrixPort },
    @{ label = "LAN Admin HTTPS";     port = $HttpsPort  },
    @{ label = "LAN Admin HTTP";      port = $HttpPort   },
    @{ label = "Push Gateway";        port = $PushPort   }
)
foreach ($p in $ports) {
    $ok = Test-TcpPort -Target $ServerIP -Port $p.port -TimeoutMs ($ConnectivityTimeoutSec*1000)
    Mark "TCP $($p.port) ($($p.label))" $ok
}
if (-not (Test-TcpPort -Target "127.0.0.1" -Port $HttpPort -TimeoutMs 600)) {
    Info "Tip: run start-clinic-services.ps1 to launch the LAN server & Synapse."
}

# ── 6. HTTP / HTTPS health endpoints ──────────────────────────────────
H1 "6. HTTP / HTTPS health endpoints"
$checks = @(
    @{ name = "Matrix /versions";   url = "http://${ServerIP}:${MatrixPort}/_matrix/client/versions";       skipTls = $false },
    @{ name = "LAN /health (HTTP)"; url = "http://${ServerIP}:${HttpPort}/health";                           skipTls = $false },
    @{ name = "LAN /health (HTTPS)";url = "https://${ServerIP}:${HttpsPort}/health";                         skipTls = $true  },
    @{ name = "Push Gateway";       url = "http://${ServerIP}:${PushPort}/_matrix/push/v1/notify";           skipTls = $false }
)
foreach ($c in $checks) {
    $code = Test-Http -Url $c.url -SkipTls:$c.skipTls -TimeoutSec $ConnectivityTimeoutSec
    $ok   = ($code -ge 200) -and ($code -lt 500)   # 404/405 is still "server is reachable"
    Mark $c.name $ok "HTTP $code"
}

# ── 7. DNS resolution (hosts file + local DNS) ────────────────────────
H1 "7. DNS resolution for clinic.local aliases"
$hosts = @($ServerDomain, "matrix.$ServerDomain", "admin.$ServerDomain")
foreach ($h in $hosts) {
    $ips = Resolve-Host $h
    $ok = ($ips.Count -gt 0) -and ($ips -contains $ServerIP)
    Mark "Resolves $h" $ok ("-> " + $(if ($ips.Count) { $ips -join ', ' } else { "NXDOMAIN" }))
}
$hostsFile = "$env:SystemRoot\System32\drivers\etc\hosts"
if (Test-Path $hostsFile) {
    $matches = Select-String -Path $hostsFile -Pattern ([regex]::Escape($ServerDomain))
    Mark "Hosts file entry for $ServerDomain" ($matches.Count -gt 0)
}

# ── 8. Windows Firewall ───────────────────────────────────────────────
H1 "8. Windows Firewall"
try {
    $profiles = Get-NetFirewallProfile -ErrorAction Stop
    foreach ($p in $profiles) {
        Mark "Firewall profile $($p.Name) enabled" $p.Enabled
    }
    $expected = @($MatrixPort, $HttpsPort, $HttpPort, $PushPort, $WebPort)
    $rules = Get-NetFirewallRule -DisplayName "CoClinic-*" -ErrorAction SilentlyContinue
    Mark "CoClinic firewall rules exist" ($rules.Count -ge 3) "$($rules.Count) CoClinic-* rule(s) present"
    # Walk the expected ports and see if any allow rule matches (any source OK since we at least want the port open)
    $fwPorts = @{}
    foreach ($r in $rules) {
        try {
            $pf = $r | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
            if ($pf.LocalPort) { $pf.LocalPort | ForEach-Object { $fwPorts[$_] = $r.DisplayName } }
        } catch {}
    }
    foreach ($p in $expected) {
        $ruleName = $fwPorts["$p"]
        if ([string]::IsNullOrWhiteSpace($ruleName)) { $ruleName = "(no CoClinic rule on this port)" }
        Mark "Firewall allows TCP/$p" ($fwPorts.ContainsKey("$p")) $ruleName
    }
} catch { Mark "Firewall check" $false $_.Exception.Message }

# ── 9. Data layout ────────────────────────────────────────────────────
H1 "9. Data directories & backups"
Mark "clinic-data/ exists" (Test-Path $DataDir) $DataDir
foreach ($d in @("synapse","uploads","logs","backups","lan-server","app-data")) {
    $p = Join-Path $DataDir $d
    Mark "  $d/" (Test-Path $p) $p
}
# Synapse homeserver.yaml + signing key
$hsYaml = Join-Path $SynDir "homeserver.yaml"
Mark "Synapse homeserver.yaml" (Test-Path $hsYaml) $hsYaml
if (Test-Path $hsYaml) {
    $y = Get-Content $hsYaml -Raw
    Mark "Synapse registration_shared_secret set" ($y -match "(?m)^registration_shared_secret:\s*\S+")
    Mark "Synapse enable_registration=true"     ($y -match "(?m)^enable_registration:\s*true\s*$")
}
# Backups
if (Test-Path $BackDir) {
    $backups = Get-ChildItem $BackDir -Filter "coclinic-backup-*.zip" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    $newest = "n/a"
    if ($backups -and $backups[0]) { $newest = $backups[0].LastWriteTime.ToString() }
    Mark "Backups present" ($backups.Count -gt 0) "$($backups.Count) backup zips, newest=$newest"
}
# Lan server log
$lanLog = Join-Path $DataDir "logs\lan-server.log"
if (Test-Path $lanLog) {
    $sz = [math]::Round((Get-Item $lanLog).Length / 1KB, 1)
    Info "LAN server log: $lanLog (${sz} KB)"
}

# ── 10. Certificates ──────────────────────────────────────────────────
H1 "10. Certificates"
$certDir = Join-Path $repoRoot "certs"
$pemCert = Join-Path $certDir "cert.pem"
$pemKey  = Join-Path $certDir "key.pem"
$pfx     = Join-Path $certDir "clinic.pfx"
Mark "cert.pem exists" (Test-Path $pemCert) $pemCert
Mark "key.pem exists"  (Test-Path $pemKey)  $pemKey
if (Test-Path $pemCert) {
    try {
        $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $pemCert
        Mark "Certificate not expired" ($cert.NotAfter -gt (Get-Date)) "expires $($cert.NotAfter.ToString('s'))"
        Mark "Certificate includes $ServerDomain SAN" (($cert.DnsNameList.Unicode -join ',') -match [regex]::Escape($ServerDomain)) ("SANs = " + ($cert.DnsNameList.Unicode -join ', '))
    } catch { Mark "Certificate parses" $false $_.Exception.Message }
}

# ── 11. Push gateway container health ─────────────────────────────────
H1 "11. Push & notification service"
$pgC = "coclinic-sygnal"
$pgRunning = (docker inspect -f '{{.State.Running}}' $pgC 2>&1) -eq "true"
Mark "Push gateway container running" $pgC
# Check Docker disk usage (non-fatal info)
try {
    $df = docker system df --format '{{json .}}' 2>&1 | ConvertFrom-Json -ErrorAction SilentlyContinue
    if ($df) { Info "Docker images size: $($df.ImagesSize) ; containers: $($df.ContainersSize) ; volumes: $($df.VolumesSize)" }
} catch {}

# ── 12. LAN server process / PID ──────────────────────────────────────
H1 "12. LAN admin server process"
$lanPidFile = Join-Path $DataDir "lan-server.pid"
$proc = Get-Process -Name "lan_server" -ErrorAction SilentlyContinue
if ($proc) {
    Mark "lan_server.exe running" $true "PID=$($proc.Id), memory=$([math]::Round($proc.WorkingSet64/1MB,1)) MB"
} else {
    $pidVal = if (Test-Path $lanPidFile) { Get-Content $lanPidFile } else { "" }
    Mark "lan_server.exe running" $false (if ($pidVal) { "stale pid=$pidVal" } else { "no process" })
}
Mark "PID file matches running process" -not (Test-Path $lanPidFile) -or ($proc -and (Get-Content $lanPidFile) -contains "$($proc.Id)")

# ── Final summary ──────────────────────────────────────────────────────
$total = $script:Report.checks.Count
$passed = ($script:Report.checks.GetEnumerator() | Where-Object { $_.Value.pass }).Count
$failed = $total - $passed

H1 "Diagnostics summary"
Write-Host ""
if ($failed -eq 0) { $sumCol = "Green" } elseif ($failed -le 3) { $sumCol = "Yellow" } else { $sumCol = "Red" }
Write-Host "  Results: $passed / $total checks passed" -ForegroundColor $sumCol
Write-Host ""
if ($failed -gt 0) {
    Write-Host "  Failed checks:" -ForegroundColor Yellow
    foreach ($kv in $script:Report.checks.GetEnumerator()) {
        if (-not $kv.Value.pass) {
            Write-Host "    - $($kv.Key): $($kv.Value.detail)" -ForegroundColor Red
        }
    }
    Write-Host ""
}
Write-Host "  Recommended actions:" -ForegroundColor Cyan
Write-Host "    · If Docker / Synapse ports failed → start services:  .\scripts\start-clinic-services.ps1"
Write-Host "    · If certs or firewall missing      → rerun setup:     .\scripts\setup-clinic.ps1 (as Admin)"
Write-Host "    · If DNS hostnames don't resolve    → check hosts file or add A-records to local DNS."
Write-Host "    · Manual backup:                     .\scripts\backup-clinic.ps1 -Verify"
Write-Host "    · Manual restore:                    .\scripts\restore-backup.ps1 -BackupFile <zip>"
Write-Host ""

# ── JSON output ────────────────────────────────────────────────────────
if ($PSBoundParameters.ContainsKey('JsonOutput')) {
    $json = $script:Report | ConvertTo-Json -Depth 8
    if ([string]::IsNullOrWhiteSpace($OutFile)) {
        $json
    } else {
        $json | Set-Content -Encoding UTF8 -Path $OutFile
        Write-Host "Report written to $OutFile"
    }
}
