<#
.SYNOPSIS
    Verifies the compiled WASC Windows Release bundle (EXE, DLLs, data/, sizes).
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$ReleaseDir
)

$ErrorActionPreference = "Stop"

if (-not $ReleaseDir) {
    $ReleaseDir = Get-ChildItem -Path (Join-Path $ProjectRoot "build\windows") -Recurse -Directory -Filter "Release" -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "flutter_windows.dll") } |
        Select-Object -First 1 -ExpandProperty FullName
}

if (-not $ReleaseDir -or -not (Test-Path $ReleaseDir)) {
    throw "Release directory not found. Run scripts\build-release.ps1 first."
}

$exe = Get-ChildItem -Path $ReleaseDir -Filter "*.exe" -File | Select-Object -First 1
if (-not $exe) { throw "No executable (*.exe) found in $ReleaseDir" }

$dlls = Get-ChildItem -Path $ReleaseDir -Filter "*.dll" -File
$flutterDll = Join-Path $ReleaseDir "flutter_windows.dll"
$dataDir = Join-Path $ReleaseDir "data"

if (-not (Test-Path $flutterDll)) { throw "Missing flutter_windows.dll in $ReleaseDir" }
if (-not (Test-Path $dataDir))    { throw "Missing data\ folder in $ReleaseDir" }

Write-Host "=== Release Bundle Verification ===" -ForegroundColor Cyan
Write-Host "  Release Dir : $ReleaseDir"
Write-Host "  Executable  : $($exe.Name) ($([math]::Round($exe.Length / 1MB, 2)) MB)"
Write-Host "  DLL count   : $($dlls.Count) file(s)"
Write-Host "  data\ exists: $(Test-Path $dataDir)"
Write-Host "  Status      : PASS" -ForegroundColor Green
exit 0
