# Builds the Windows release of VideoCompressor into dist\windows\VideoCompressor
# and zips it as dist\VideoCompressor-windows-x64.zip.

# Why the staging folder: Flutter's Windows CMake/MSVC build fails when the
# project path contains Cyrillic or other non-ASCII characters. If the project
# lives in such a path, this script mirrors it to C:\Users\Public\video_compressor_build_stage,
# builds there and copies the portable app back into dist\.

[CmdletBinding()]
param(
    [switch]$SkipZip
)

$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

# Versioning: VERSION is the single source of truth for the release version;
# pubspec.yaml carries version+build. Refuse to build if they drifted apart.
$versionFile = Join-Path $root 'VERSION'
$pubspecFile = Join-Path $root 'pubspec.yaml'
if (Test-Path $versionFile) {
    $releaseVersion = ([IO.File]::ReadAllText($versionFile)).Trim()
    $pubText = [IO.File]::ReadAllText($pubspecFile)
    if ($pubText -notmatch ('(?m)^version:\s*' + [regex]::Escape($releaseVersion) + '\+\d+\s*$')) {
        throw "Version mismatch: VERSION=$releaseVersion but pubspec.yaml differs. Run tools\bump_version.ps1 first."
    }
    Write-Host "Building VideoCompressor $releaseVersion"
}

$hasNonAscii = @($root.ToCharArray() | Where-Object { [int]$_ -gt 127 }).Count -gt 0
$stage = $null

function Invoke-Flutter {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$FlutterArgs)
    & flutter @FlutterArgs
    if ($LASTEXITCODE -ne 0) {
        throw "flutter $($FlutterArgs -join ' ') failed with exit code $LASTEXITCODE"
    }
}

$buildRoot = $root
if ($hasNonAscii) {
    $stage = Join-Path $env:PUBLIC 'video_compressor_build_stage'
    if (-not $stage) { throw 'PUBLIC environment variable is not set' }
    Write-Host "Non-ASCII project path detected; staging to $stage"
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    robocopy $root $stage /E /XD build .dart_tool dist .idea ephemeral /XF build_windows.log build_full.log *.iml | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }
    $buildRoot = $stage
}

Push-Location $buildRoot
try {
    Invoke-Flutter pub get
    Invoke-Flutter build windows --release
} finally {
    Pop-Location
}

$built = Join-Path $buildRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $built 'VideoCompressor.exe'))) {
    throw "Build output not found: $built\VideoCompressor.exe"
}

$dest = Join-Path $root 'dist\windows\VideoCompressor'
if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Copy-Item (Join-Path $built '*') $dest -Recurse -Force

# Bundle the separate user-facing README files (English/Russian) in the
# portable folder/zip. The repository's main README.md / README.ru.md are
# developer documentation and are intentionally not shipped.
foreach ($doc in @('README_USER.md', 'README_USER_RU.md')) {
    $docPath = Join-Path $PSScriptRoot $doc
    if (-not (Test-Path $docPath)) {
        throw "Missing user README: $docPath"
    }
    Copy-Item $docPath (Join-Path $dest $doc) -Force
}

# Bundle the official yt-dlp.exe for YouTube/Shorts sources. The fetch script
# downloads only from github.com/yt-dlp/yt-dlp releases and verifies SHA-256.
$fetchYtDlp = Join-Path $root 'tools\fetch_ytdlp.ps1'
if (-not (Test-Path $fetchYtDlp)) { throw "Missing $fetchYtDlp" }
& $fetchYtDlp
$ytDlp = Join-Path $root 'tools\bin\yt-dlp.exe'
if (-not (Test-Path $ytDlp)) { throw "yt-dlp.exe not available at $ytDlp" }
Copy-Item $ytDlp (Join-Path $dest 'yt-dlp.exe') -Force

if (-not $SkipZip) {
    $zip = Join-Path $root 'dist\VideoCompressor-windows-x64.zip'
    if (Test-Path $zip) { Remove-Item -Force $zip }
    Compress-Archive -Path $dest -DestinationPath $zip -CompressionLevel Optimal
    Write-Host "Archive: $zip"
}

if ($stage -and (Test-Path $stage)) {
    Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
}

Write-Host "Portable app: $dest\VideoCompressor.exe"
