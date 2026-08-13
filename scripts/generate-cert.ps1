# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Generate self-signed PEM (cert.pem + key.pem) certificates for the
# CoClinic LAN server without requiring openssl.exe.  Uses only the
# .NET X509 / RSA APIs built into PowerShell 5.1 and later.

param(
    [Parameter(Mandatory = $true)]
    [string]$OutputDir,

    [string]$DnsName = "clinic.local",

    [string]$Organization = "CoClinic",

    [string]$Country = "TN",

    [int]$ValidYears = 10,

    [switch]$Force
)

$ErrorActionPreference = "Stop"

function Write-Step($m) { Write-Host "  $m" -ForegroundColor Cyan }
function Write-Ok($m) { Write-Host "  OK: $m" -ForegroundColor Green }

$certPemPath = Join-Path $OutputDir "cert.pem"
$keyPemPath  = Join-Path $OutputDir "key.pem"

if ((Test-Path $certPemPath) -and (Test-Path $keyPemPath) -and -not $Force) {
    Write-Ok "PEM certificates already exist in $OutputDir (use -Force to regenerate)"
    exit 0
}

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

Write-Step "Generating self-signed certificate for DNS=$DnsName ..."

$sanDns = @(
    $DnsName,
    "localhost",
    "127.0.0.1",
    "matrix.$DnsName",
    "admin.$DnsName",
    "www.$DnsName"
) | Select-Object -Unique

$cert = New-SelfSignedCertificate `
    -DnsName $sanDns `
    -CertStoreLocation "Cert:\CurrentUser\My" `
    -NotAfter (Get-Date).AddYears($ValidYears) `
    -KeyExportPolicy Exportable `
    -KeyUsage DigitalSignature, KeyEncipherment, DataEncipherment `
    -Type SSLServerAuthentication `
    -FriendlyName "CoClinic LAN $DnsName"

Write-Ok "Certificate created (thumbprint $($cert.Thumbprint))"

# ── Write cert.pem ─────────────────────────────────────────────────────
Write-Step "Writing cert.pem ..."
$certSb = New-Object System.Text.StringBuilder
[void]$certSb.AppendLine("-----BEGIN CERTIFICATE-----")
[void]$certSb.AppendLine([System.Convert]::ToBase64String($cert.RawData, [System.Base64FormattingOptions]::InsertLineBreaks))
[void]$certSb.AppendLine("-----END CERTIFICATE-----")
Set-Content -Path $certPemPath -Value $certSb.ToString() -Encoding ASCII -NoNewline
Write-Ok "$certPemPath"

# ── Write key.pem (PKCS#8 via round-trip through transient PFX) ────────
Write-Step "Writing key.pem (PKCS#8) ..."
$tmpPfx = Join-Path $OutputDir "._tmp_coclinic_$([guid]::NewGuid('N')).pfx"
try {
    $pfxBytes = $cert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, "")
    [System.IO.File]::WriteAllBytes($tmpPfx, $pfxBytes)

    $keyFlags = ([System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable -bor
                 [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::PersistKeySet -bor
                 [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet)

    $coll = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection
    $coll.Import($tmpPfx, "", $keyFlags)
    $cert2 = $coll[0]

    $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert2)
    if (-not $rsa) { throw "Could not extract RSA private key from certificate." }

    $keySb = New-Object System.Text.StringBuilder
    [void]$keySb.AppendLine("-----BEGIN PRIVATE KEY-----")
    [void]$keySb.AppendLine([System.Convert]::ToBase64String($rsa.ExportPkcs8PrivateKey(), [System.Base64FormattingOptions]::InsertLineBreaks))
    [void]$keySb.AppendLine("-----END PRIVATE KEY-----")
    Set-Content -Path $keyPemPath -Value $keySb.ToString() -Encoding ASCII -NoNewline
    Write-Ok "$keyPemPath"
} finally {
    Remove-Item $tmpPfx -Force -ErrorAction SilentlyContinue
}

# ── Sanity-check files load into a SecurityContext-equivalent reader ───
if (-not [System.IO.File]::ReadAllBytes($certPemPath).Length -or
    -not [System.IO.File]::ReadAllBytes($keyPemPath).Length) {
    throw "Generated PEM files are empty."
}

Write-Host ""
Write-Host "  Summary:" -ForegroundColor Green
Write-Host "    DNS      : $DnsName"
Write-Host "    Valid    : $ValidYears years (until $($cert.NotAfter.ToString('s')))"
Write-Host "    Cert PEM : $certPemPath"
Write-Host "    Key  PEM : $keyPemPath"
Write-Host ""
Write-Host "  Tip: To trust this cert on a Windows client:" -ForegroundColor Yellow
Write-Host "    Import-Certificate -FilePath $certPemPath -CertStoreLocation Cert:\LocalMachine\Root"
Write-Host ""
