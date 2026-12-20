# Bumps the project version in VERSION, pubspec.yaml, lib/version.dart and
# tools/SHARE_README.txt (first line). Build number defaults to previous + 1.
#
# Usage:
#   pwsh -File tools\bump_version.ps1 -NewVersion 1.0.3
#   pwsh -File tools\bump_version.ps1 -NewVersion 1.1.0 -Build 10

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$NewVersion,

    [int]$Build = 0
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$utf8 = New-Object System.Text.UTF8Encoding($false)

$pubPath = Join-Path $root 'pubspec.yaml'
$pub = [IO.File]::ReadAllText($pubPath)
$match = [regex]::Match($pub, '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (-not $match.Success) {
    throw 'pubspec.yaml version must look like: version: 1.0.2+4'
}
$currentVersion = $match.Groups[1].Value
$currentBuild = [int]$match.Groups[2].Value
if ($Build -le 0) { $Build = $currentBuild + 1 }

$pub = [regex]::Replace(
    $pub,
    '(?m)^version:\s*\d+\.\d+\.\d+\+\d+\s*$',
    "version: $NewVersion+$Build"
)
[IO.File]::WriteAllText($pubPath, $pub, $utf8)
[IO.File]::WriteAllText((Join-Path $root 'VERSION'), "$NewVersion`n", $utf8)

$versionDartPath = Join-Path $root 'lib\version.dart'
$versionDart = [IO.File]::ReadAllText($versionDartPath)
$updatedDart = [regex]::Replace(
    $versionDart,
    "const String kAppVersion = '[^']+';",
    "const String kAppVersion = '$NewVersion';"
)
if ($updatedDart -notmatch [regex]::Escape("'$NewVersion'")) {
    throw 'lib/version.dart does not contain kAppVersion = ...'
}
[IO.File]::WriteAllText($versionDartPath, $updatedDart, $utf8)

$sharePath = Join-Path $root 'tools\SHARE_README.txt'
if (Test-Path $sharePath) {
    $share = [IO.File]::ReadAllText($sharePath)
    $updatedShare = [regex]::Replace(
        $share,
        '(?m)^VideoCompressor \d+\.\d+\.\d+',
        "VideoCompressor $NewVersion"
    )
    if ($updatedShare -ne $share) {
        [IO.File]::WriteAllText($sharePath, $updatedShare, $utf8)
    }
}

Write-Host "Version bumped: $currentVersion -> $NewVersion (build $Build)"
Write-Host "Now update CHANGELOG.md, rebuild, commit and tag v$NewVersion."
