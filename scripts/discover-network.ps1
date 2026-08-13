# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# CoClinic Network Discovery & Connectivity Validation.
#
# What this script does (non-destructive -- nothing is configured permanently):
#   1. Advertises `_coclinic._tcp.local` over mDNS so Android/iOS/macOS/Linux
#      clients on the same LAN can auto-discover the clinic server hostname
#      and port, avoiding manual IP typing on every device.
#   2. Performs a fast TCP sweep of the configured clinic subnet so the admin
#      can visually confirm which client devices are reachable from the server.
#   3. Reports MTU / latency / gateway reachability so network admins can
#      triage connection problems from a single report.
#
# Usage (run from an elevated shell for mDNS registration):
#   .\scripts\discover-network.ps1
#   .\scripts\discover-network.ps1 -SkipMDNS -Subnet 192.168.1.0/24 -Ports 22,80,443,8080
#   .\scripts\discover-network.ps1 -JsonReport report.json

param(
    [string]$Subnet = "",
    [int[]]$Ports = @(22, 80, 443, 445, 3389, 8080, 8081, 8008, 8082, 52784),
    [switch]$SkipMDNS,
    [switch]$SkipSweep,
    [string]$JsonReport = "",
    [int]$SweepTimeoutMs = 250
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$envFile  = Join-Path $repoRoot "scripts\_clinic-env.ps1"

# ── Helpers ────────────────────────────────────────────────────────────
function H1($m) { Write-Host ""; Write-Host ("═"*72) -ForegroundColor Cyan; Write-Host "  $m" -ForegroundColor Cyan; Write-Host ("═"*72) -ForegroundColor Cyan }
function OK($m) { Write-Host "  [OK]   $m" -ForegroundColor Green }
function INFO($m) { Write-Host "  ·      $m" -ForegroundColor Gray }
function WARN($m){ Write-Host "  [!]    $m" -ForegroundColor Yellow }
function BAD($m) { Write-Host "  [FAIL] $m" -ForegroundColor Red   }
function Test-TcpPortFast([string]$Target, [int]$Port, [int]$Ms = 300) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $a = $c.BeginConnect($Target, $Port, $null, $null)
        if ($a.AsyncWaitHandle.WaitOne($Ms, $false)) { $c.EndConnect($a) | Out-Null; $c.Close(); return $true }
        $c.Close()
    } catch {}
    return $false
}
function Invoke-PingFast([string]$Target, [int]$Ms = 400) {
    try {
        $pinger = New-Object System.Net.NetworkInformation.Ping
        $reply = $pinger.Send($Target, $Ms, [byte[]]@(0xAA,0xBB,0xCC,0xDD))
        if ($reply -and $reply.Status -eq "Success") { return $reply.RoundtripTime }
    } catch {}
    return $null
}

# ── Load clinic environment ────────────────────────────────────────────
$ServerIP     = "192.168.1.100"
$ServerDomain = "clinic.local"
$HttpsPort    = 8080
$HttpPort     = 8081
$MatrixPort   = 8008
$PushPort     = 8082
$WebPort      = 52784
if (Test-Path $envFile) {
    . $envFile
    $ServerIP     = $serverIP
    $ServerDomain = $serverDomain
    $HttpsPort    = [int]$httpsPort
    $HttpPort     = [int]$httpPort
    $MatrixPort   = [int]$matrixPort
    $PushPort     = [int]$pushPort
    $WebPort      = [int]$webPort
}
if ([string]::IsNullOrWhiteSpace($Subnet)) {
    $parts = $ServerIP -split '\.'
    if ($parts.Count -eq 4) { $Subnet = "$($parts[0]).$($parts[1]).$($parts[2]).0/24" } else { $Subnet = "192.168.1.0/24" }
}

H1 "CoClinic LAN discovery & connectivity report"
INFO "Host     : $env:COMPUTERNAME"
INFO "User     : $env:USERDOMAIN\$env:USERNAME"
INFO "Server   : $ServerDomain / $ServerIP"
INFO "Subnet   : $Subnet"
INFO "Service ports: Matrix=$MatrixPort HTTPS=$HttpsPort HTTP=$HttpPort Push=$PushPort Web=$WebPort"

# ── 1. Local interface & default gateway ──────────────────────────────
H1 "1. Local interfaces & gateway"
$gwOk = $false
foreach ($iface in Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object Status -eq "Up") {
    $ips = Get-NetIPAddress -InterfaceAlias $iface.InterfaceAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
    if (-not $ips) { continue }
    foreach ($ip in $ips) {
        $gw = (Get-NetRoute -InterfaceAlias $iface.InterfaceAlias -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue | Select-Object -First 1).NextHop
        $ms = if ($gw) { Invoke-PingFast $gw 600 } else { $null }
        $isMine = ($ip.IPAddress -eq $ServerIP)
        $marker = if ($isMine) { " ← configured server IP" } else { "" }
        if ($isMine) { OK ("$($ip.IPAddress)/$($ip.PrefixLength) on $($iface.InterfaceAlias) (GW=$gw, ping=$(if ($ms -ne $null) {"${ms}ms"} else {"N/A"})$marker") }
        else       { INFO("$($ip.IPAddress)/$($ip.PrefixLength) on $($iface.InterfaceAlias) (GW=$gw, ping=$(if ($ms -ne $null) {"${ms}ms"} else {"N/A"})$marker") }
        if ($gw -and $ms -ne $null) { $gwOk = $true }
    }
}
if ($gwOk) { OK "Default gateway reachable" } else { WARN "Could not ping default gateway - check cabling / Wi-Fi / VLAN" }

# ── 2. DNS / hosts resolution of the clinic hostnames ─────────────────
H1 "2. DNS / hosts resolution"
$hosts = @($ServerDomain, "matrix.$ServerDomain", "admin.$ServerDomain", "www.$ServerDomain")
$allResolved = $true
foreach ($h in $hosts) {
    try {
        $ips = [System.Net.Dns]::GetHostAddresses($h) | Where-Object AddressFamily -eq InterNetwork
        $ipStr = ($ips.IPAddressToString -join ', ')
        $mat = ($ips.IPAddressToString -contains $ServerIP)
        if ($mat) { OK   ("$h  →  $ipStr") } else { WARN("$h  →  $ipStr  (missing expected $ServerIP)") ; $allResolved = $false }
    } catch { BAD("$h  →  NXDOMAIN or error"); $allResolved = $false }
}
if (-not $allResolved) { WARN "Run setup-clinic.ps1 (as Admin) again to refresh hosts-file entries, or add A-records to your internal DNS." }

# ── 3. Self reachability (can we reach our own published services?) ──
H1 "3. Self reachability (server → server via configured host)"
$localChecks = @(
    @{ name = "Matrix /versions";   uri = "http://${ServerDomain}:${MatrixPort}/_matrix/client/versions" },
    @{ name = "LAN HTTP /health";   uri = "http://${ServerDomain}:${HttpPort}/health" },
    @{ name = "LAN HTTPS /health";  uri = "https://${ServerDomain}:${HttpsPort}/health" }
)
Add-Type -AssemblyName System.Net.Http
$handler = New-Object System.Net.Http.SocketsHttpHandler
$handler.SslOptions.RemoteCertificateValidationCallback = { $true }
$client  = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromSeconds(3)
foreach ($c in $localChecks) {
    try {
        $res = $client.GetAsync($c.uri).Result
        $code = [int]$res.StatusCode
        if ($code -ge 200 -and $code -lt 500) { OK   ("$($c.name)  HTTP $code") } else { WARN("$($c.name)  HTTP $code") }
    } catch { BAD("$($c.name)  $($_.Exception.InnerException.Message)") }
}
$client.Dispose(); $handler.Dispose()

# ── 4. mDNS advertisement (optional) ──────────────────────────────────
H1 "4. mDNS (Bonjour / ZeroConf) service advertisement"
if ($SkipMDNS) {
    WARN "Skipped mDNS advertisement (-SkipMDNS)"
} else {
    # Try to use a built-in Windows DLL for mDNS (Dnssd.dll via P/Invoke) to
    # advertise _coclinic._tcp.local. This is best-effort and runs until the
    # script exits (Ctrl+C). Falls back to writing a usable netsh / Bonjour
    # SDK command if the API is unavailable.
    $serviceHost = $ServerDomain
    $coclinicSvc = "_coclinic._tcp"
    $txtRecord = "ver=1;host=$ServerDomain;ip=$ServerIP;matrix=$MatrixPort;https=$HttpsPort;http=$HttpPort;push=$PushPort"
    try {
        $source = @"
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class Dnssd {
    [DllImport("dnsapi.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern int DnsServiceRegister(ref IntPtr handle, uint flags, IntPtr hScope, string sName, string sType, string sDomain, string host, ushort port, ushort txtCount, IntPtr txtRecords, IntPtr callback, IntPtr context);
    [DllImport("dnsapi.dll")] public static extern int DnsServiceDeRegister(IntPtr handle, IntPtr reserved);
}
"@
        Add-Type -TypeDefinition $source -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
        $handle = [IntPtr]::Zero
        $ret = [Dnssd]::DnsServiceRegister([ref]$handle, 0, [IntPtr]::Zero, "CoClinic Clinic", $coclinicSvc, "local", $serviceHost, [ushort]$HttpsPort, 0, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
        if ($ret -eq 0) {
            OK "mDNS: registered $coclinicSvc.local (CoClinic Clinic → $serviceHost :$HttpsPort)"
            INFO "Clients supporting mDNS service discovery (Android ZeroConf, iOS Bonjour, avahi) can now find this server automatically."
            INFO "TXT records: $txtRecord"
        } else {
            WARN "DnsServiceRegister returned $ret.  Windows mDNS APIs may require elevated privileges."
            INFO "Alternative: install Bonjour Print Services or enable the 'DNS Client' service."
        }
        $global:DnssdHandle = $handle
    } catch {
        WARN "Unable to P/Invoke DnsServiceRegister: $($_.Exception.Message)"
        INFO "Tip: install Bonjour SDK or run 'dns-sd -R CoClinic $coclinicSvc local $HttpsPort $serviceHost' from a Bonjour-enabled shell."
    }
}

# ── 5. Subnet sweep ────────────────────────────────────────────────────
if (-not $SkipSweep) {
    H1 "5. Subnet sweep ($Subnet) -- hosts alive on clinic LAN"
    # Parse subnet (only /24 supported)
    $null = $Subnet -match '^(\d+)\.(\d+)\.(\d+)\.(\d+)/(\d+)$'
    if (-not $Matches) { WARN "Can't parse subnet '$Subnet' (expected A.B.C.D/24). Skipping sweep." }
    else {
        $a,$b,$c,$d,$prefix = [int]$Matches[1],[int]$Matches[2],[int]$Matches[3],[int]$Matches[4],[int]$Matches[5]
        if ($prefix -ne 24) { WARN "Only /24 subnets can be swept by this script (got /$prefix). Skipping sweep." }
        else {
            $prefix = "$a.$b.$c."
            $live = New-Object System.Collections.ArrayList
            $total = 254
            Write-Host "  Sweeping $prefix[1..254]   (timeout=${SweepTimeoutMs}ms/ping) -- this takes ~30s" -ForegroundColor Gray
            $jobs = 1..254 | ForEach-Object {
                $ip = "$prefix$_"
                Start-Job -ArgumentList $ip,$SweepTimeoutMs,$Ports -ScriptBlock {
                    param($ip,$to,$ports)
                    $r = @{ ip = $ip; ping = $null; ports = @() }
                    try {
                        $p = New-Object System.Net.NetworkInformation.Ping
                        $rep = $p.Send($ip, $to, [byte[]]@(1,2,3,4))
                        if ($rep.Status -eq "Success") {
                            $r.ping = $rep.RoundtripTime
                            foreach ($pt in $ports) {
                                try {
                                    $tc = New-Object System.Net.Sockets.TcpClient
                                    $ar = $tc.BeginConnect($ip, $pt, $null, $null)
                                    if ($ar.AsyncWaitHandle.WaitOne([Math]::Max(80,[int]($to/4)), $false)) {
                                        $tc.EndConnect($ar) | Out-Null
                                        $r.ports += $pt
                                    }
                                    $tc.Close()
                                } catch {}
                            }
                        }
                    } catch {}
                    [pscustomobject]$r
                }
            }
            $null = $jobs | Wait-Job -Timeout 60
            $results = $jobs | Receive-Job -ErrorAction SilentlyContinue
            $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
            foreach ($r in ($results | Sort-Object { [int](($_.ip -split '\.')[3]) })) {
                if ($r.ping -ne $null) {
                    [void]$live.Add($r)
                    $ptStr = if ($r.ports.Count) { " ports:$($r.ports -join ',')" } else { "" }
                    $marker = if ($r.ip -eq $ServerIP) { "  ← server" } else { "" }
                    INFO ("{0,-16}  {1,5} ms{2}{3}" -f $r.ip, $r.ping, $ptStr, $marker)
                }
            }
            Write-Host ""
            OK ("$($live.Count) / $total hosts alive on $Subnet")
            if ($live.Count -eq 0) { WARN "No reachable peers.  Are Wi-Fi isolation / VLAN segmentation / guest network enabled on the access point?" }
        }
    }
}

# ── 6. Summary / JSON report ──────────────────────────────────────────
H1 "Summary"
INFO "To re-run this validation: $($MyInvocation.MyCommand.Definition)"
INFO "To fix common issues:"
INFO "  - DNS missing     → .\scripts\setup-clinic.ps1 -SkipDocker -SkipSSL (as Administrator)"
INFO "  - Services down   → .\scripts\start-clinic-services.ps1"
INFO "  - Full audit      → .\scripts\diagnose-network.ps1"
INFO "  - Manual backup   → .\scripts\backup-clinic.ps1 -Verify"
Write-Host ""

if (-not [string]::IsNullOrWhiteSpace($JsonReport)) {
    $doc = [ordered]@{
        generatedAt = (Get-Date -Format s)
        server = [ordered]@{ ip = $ServerIP; domain = $ServerDomain; matrixPort = $MatrixPort; httpsPort = $HttpsPort; httpPort = $HttpPort; pushPort = $PushPort; webPort = $WebPort }
        subnet  = $Subnet
    }
    if ($live.Count) { $doc["liveHosts"] = $live }
    $doc | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -Path $JsonReport
    OK "Wrote JSON discovery report to $JsonReport"
}

# Clean up mDNS handle if we opened one.
if ($global:DnssdHandle -and $global:DnssdHandle -ne [IntPtr]::Zero) {
    try { [void][Dnssd]::DnsServiceDeRegister($global:DnssdHandle, [IntPtr]::Zero) } catch {}
}
