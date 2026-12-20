# Downloads the official yt-dlp Windows executable used for YouTube/Shorts
# sources into tools\bin\yt-dlp.exe and verifies its SHA-256 against the
# SHA2-256SUMS asset from the same official GitHub release.
#
# Source (official project): https://github.com/yt-dlp/yt-dlp
# License: Unlicense (public domain).
[CmdletBinding()]
param(
    [string]$Version = '2026.12.12',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$binDir = Join-Path $root 'tools\bin'
$target = Join-Path $binDir 'yt-dlp.exe'

if ((Test-Path $target) -and -not $Force) {
    Write-Host "yt-dlp already present: $target"
    exit 0
}

New-Item -ItemType Directory -Force -Path $binDir | Out-Null
$baseUrl = "https://github.com/yt-dlp/yt-dlp/releases/download/$Version"
$tmpDir = Join-Path $env:TEMP ("ytdlp_fetch_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
try {
    $exeTmp = Join-Path $tmpDir 'yt-dlp.exe'
    $sumsTmp = Join-Path $tmpDir 'SHA2-256SUMS'
    Write-Host "Downloading yt-dlp $Version from official GitHub releases..."
    Invoke-WebRequest -Uri "$baseUrl/yt-dlp.exe" -OutFile $exeTmp -UseBasicParsing -TimeoutSec 180
    Invoke-WebRequest -Uri "$baseUrl/SHA2-256SUMS" -OutFile $sumsTmp -UseBasicParsing -TimeoutSec 60

    $sumLine = Get-Content $sumsTmp | Where-Object { $_ -match '(^|\s)yt-dlp\.exe$' } | Select-Object -First 1
    if (-not $sumLine) { throw 'yt-dlp.exe checksum not found in SHA2-256SUMS' }
    $expected = (($sumLine -split '\s+')[0]).Trim().ToLowerInvariant()
    $actual = (Get-FileHash -Path $exeTmp -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($expected.Length -ne 64 -or $actual -ne $expected) {
        throw "SHA-256 mismatch for yt-dlp.exe (expected $expected, got $actual)"
    }
    Write-Host "SHA-256 verified: $actual"
    Move-Item -Force -Path $exeTmp -Destination $target

    $versionOut = (& $target --version 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "yt-dlp --version failed: $versionOut" }
    Write-Host "yt-dlp ready: $target ($versionOut)"
} finally {
    Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
}
