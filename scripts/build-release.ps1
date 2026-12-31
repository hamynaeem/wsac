<#
.SYNOPSIS
    Cleans, analyzes, tests, and builds the WASC Flutter Windows x64 Release binary.
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [switch]$SkipClean,
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
Push-Location $ProjectRoot
try {
    if (-not (Test-Path "pubspec.yaml")) {
        throw "pubspec.yaml not found in $ProjectRoot"
    }

    if (-not $SkipClean) {
        Write-Host "[1/4] Cleaning previous build..." -ForegroundColor Cyan
        flutter clean
    }

    Write-Host "[2/4] Restoring packages (flutter pub get)..." -ForegroundColor Cyan
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed (exit $LASTEXITCODE)." }

    Write-Host "[3/4] Running static analysis (flutter analyze)..." -ForegroundColor Cyan
    flutter analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed (exit $LASTEXITCODE)." }

    if (-not $SkipTests) {
        Write-Host "[3b/4] Running automated tests (flutter test)..." -ForegroundColor Cyan
        flutter test
        if ($LASTEXITCODE -ne 0) { throw "flutter test failed (exit $LASTEXITCODE)." }
    }

    Write-Host "[4/4] Building Windows x64 Release..." -ForegroundColor Cyan
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed (exit $LASTEXITCODE)." }

    # Detect actual release directory dynamically
    $releaseDir = Get-ChildItem -Path "build\windows" -Recurse -Directory -Filter "Release" -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "flutter_windows.dll") } |
        Select-Object -First 1 -ExpandProperty FullName

    if (-not $releaseDir) {
        throw "Flutter Windows Release output directory not found under build\windows."
    }

    Write-Host "Release build succeeded: $releaseDir" -ForegroundColor Green
    return $releaseDir
} finally {
    Pop-Location
}
