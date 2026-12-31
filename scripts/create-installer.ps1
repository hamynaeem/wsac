<#
.SYNOPSIS
    Compiles the Inno Setup 6 installer (dist\WASC-Setup-<version>.exe).
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$ReleaseDir,
    [string]$AppVersion
)

$ErrorActionPreference = "Stop"

# Read version dynamically from pubspec.yaml if not passed
if (-not $AppVersion) {
    $pub = Get-Content (Join-Path $ProjectRoot "pubspec.yaml") -Raw
    if ($pub -match 'version:\s*([0-9]+\.[0-9]+\.[0-9]+)') {
        $AppVersion = $Matches[1]
    } else {
        $AppVersion = "1.0.0"
    }
}

# Detect release dir dynamically
if (-not $ReleaseDir) {
    $ReleaseDir = Get-ChildItem -Path (Join-Path $ProjectRoot "build\windows") -Recurse -Directory -Filter "Release" -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "flutter_windows.dll") } |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $ReleaseDir) { throw "Release directory not found. Run build-release.ps1 first." }

$exe = Get-ChildItem -Path $ReleaseDir -Filter "*.exe" -File | Select-Object -First 1
if (-not $exe) { throw "No .exe found in $ReleaseDir" }

# Locate ISCC.exe
$iscc = (Get-Command iscc -ErrorAction SilentlyContinue).Source
if (-not $iscc) {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $iscc = $c; break }
    }
}
if (-not $iscc) {
    throw "Inno Setup 6 (ISCC.exe) not found. Install via: winget install --id JRSoftware.InnoSetup --scope user"
}

$distDir = Join-Path $ProjectRoot "dist"
if (-not (Test-Path $distDir)) { New-Item -ItemType Directory -Path $distDir -Force | Out-Null }

$issPath = Join-Path $ProjectRoot "installer\WASC-Setup.iss"
Write-Host "Compiling installer with $iscc ..." -ForegroundColor Cyan
& $iscc "/DMyAppVersion=$AppVersion" "/DMyAppExeName=$($exe.Name)" "/DMyReleaseDir=$ReleaseDir" "/DMyOutputDir=$distDir" $issPath
if ($LASTEXITCODE -ne 0) { throw "Inno Setup compilation failed (exit $LASTEXITCODE)." }

$setupExe = Join-Path $distDir "WASC-Setup-$AppVersion.exe"
if (-not (Test-Path $setupExe)) { throw "Expected installer not found: $setupExe" }

$sizeMb = [math]::Round((Get-Item $setupExe).Length / 1MB, 2)
Write-Host "Installer created: $setupExe ($sizeMb MB)" -ForegroundColor Green
exit 0
