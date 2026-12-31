<#
.SYNOPSIS
    Master one-command build pipeline for WASC Windows EXE & Setup Installer.
#>
[CmdletBinding()]
param(
    [switch]$SkipClean,
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$distDir = Join-Path $ProjectRoot "dist"
if (-not (Test-Path $distDir)) { New-Item -ItemType Directory -Path $distDir -Force | Out-Null }
$reportPath = Join-Path $distDir "build-report.txt"
$started = Get-Date

function Log-Report($line) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    "[$ts] $line" | Tee-Object -FilePath $reportPath -Append
}

"=== WASC Windows Production Build Report ===" | Set-Content -Path $reportPath
Log-Report "Project Root: $ProjectRoot"

try {
    Log-Report "Step 1: Checking environment..."
    & (Join-Path $PSScriptRoot "check-environment.ps1")
    if ($LASTEXITCODE -ne 0) {
        Log-Report "FAILED: Missing required build tools. See output above."
        exit 1
    }

    Log-Report "Step 2: Building Windows x64 Release..."
    $releaseDir = & (Join-Path $PSScriptRoot "build-release.ps1") -ProjectRoot $ProjectRoot -SkipClean:$SkipClean -SkipTests:$SkipTests
    Log-Report "Release Dir: $releaseDir"

    Log-Report "Step 3: Verifying compiled bundle..."
    & (Join-Path $PSScriptRoot "verify-build.ps1") -ProjectRoot $ProjectRoot -ReleaseDir $releaseDir
    if ($LASTEXITCODE -ne 0) { throw "Bundle verification failed." }

    Log-Report "Step 4: Creating Inno Setup installer..."
    & (Join-Path $PSScriptRoot "create-installer.ps1") -ProjectRoot $ProjectRoot -ReleaseDir $releaseDir
    if ($LASTEXITCODE -ne 0) { throw "Installer creation failed." }

    $elapsed = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    Log-Report "SUCCESS: Production build & installer completed in ${elapsed}s."
    exit 0
} catch {
    Log-Report "FAILED: $_"
    exit 1
}
