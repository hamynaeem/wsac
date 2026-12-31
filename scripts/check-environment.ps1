<#
.SYNOPSIS
    Verifies all required build tools for Windows Automation Center (WASC).
.DESCRIPTION
    Checks Flutter SDK, Dart SDK, Windows desktop support, CMake, Visual Studio C++
    compiler (via vswhere), Windows SDK, Inno Setup 6, and free disk space.
    Exits with non-zero code when critical build tools are missing.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Continue"
$missing = @()

function Write-Check($Name, $Ok, $Detail) {
    if ($Ok) {
        Write-Host "[OK]      $Name : $Detail" -ForegroundColor Green
    } else {
        Write-Host "[MISSING] $Name : $Detail" -ForegroundColor Red
        $script:missing += $Name
    }
}

Write-Host "=== WASC Windows Build Environment Check ===" -ForegroundColor Cyan

# 1. Flutter & Dart
$flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
if ($flutterCmd) {
    Write-Check "Flutter SDK" $true $flutterCmd.Source
} else {
    Write-Check "Flutter SDK" $false "Install Flutter stable and add flutter\bin to PATH."
}

$dartCmd = Get-Command dart -ErrorAction SilentlyContinue
if ($dartCmd) {
    Write-Check "Dart SDK" $true $dartCmd.Source
} else {
    Write-Check "Dart SDK" $false "Included with Flutter SDK."
}

# 2. Visual Studio 2022 C++ Build Tools (via vswhere)
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsFound = $null
if (Test-Path $vswhere) {
    $vsFound = & $vswhere -all -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1
}
if ($vsFound) {
    Write-Check "Visual Studio C++ Tools" $true $vsFound
} else {
    Write-Check "Visual Studio C++ Tools" $false "Install 'Desktop development with C++' via VS Installer: Start-Process `"$vswhere`" (or setup.exe) -Verb RunAs"
}

# 3. CMake (either in PATH or inside VS installation)
$cmakePath = (Get-Command cmake -ErrorAction SilentlyContinue).Source
if (-not $cmakePath -and $vsFound) {
    $vsCmake = Join-Path $vsFound "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
    if (Test-Path $vsCmake) { $cmakePath = $vsCmake }
}
if ($cmakePath) {
    Write-Check "CMake" $true $cmakePath
} else {
    Write-Check "CMake" $false "Installed automatically with Visual Studio 'Desktop development with C++' workload."
}

# 4. Windows 10/11 SDK
$winSdkKits = "C:\Program Files (x86)\Windows Kits\10\Include"
$sdkVers = @()
if (Test-Path $winSdkKits) {
    $sdkVers = Get-ChildItem $winSdkKits -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
}
if ($sdkVers.Count -gt 0) {
    Write-Check "Windows SDK" $true ($sdkVers -join ", ")
} else {
    Write-Check "Windows SDK" $false "Install Windows 10/11 SDK via Visual Studio 'Desktop development with C++' workload."
}

# 5. Inno Setup 6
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
if ($iscc) {
    Write-Check "Inno Setup 6" $true $iscc
} else {
    Write-Check "Inno Setup 6" $false "Run: winget install --id JRSoftware.InnoSetup --scope user"
}

# 6. Disk Space summary
Write-Host ""
Write-Host "--- Disk Space ---" -ForegroundColor Cyan
[System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' } | ForEach-Object {
    $free = [math]::Round($_.AvailableFreeSpace / 1GB, 2)
    $tot  = [math]::Round($_.TotalSize / 1GB, 2)
    $color = if ($free -lt 15) { "Yellow" } else { "Green" }
    Write-Host ("  {0}  {1} GB free / {2} GB total" -f $_.Name, $free, $tot) -ForegroundColor $color
}

Write-Host ""
if ($missing.Count -gt 0) {
    Write-Host "Environment check FAILED. Missing: $($missing -join ', ')" -ForegroundColor Red
    Write-Host "Tip: To install VS C++ Build Tools without filling C:, open Visual Studio Installer and choose D:\VSBuildTools." -ForegroundColor Yellow
    exit 1
}

Write-Host "All required Windows build tools are available." -ForegroundColor Green
exit 0
