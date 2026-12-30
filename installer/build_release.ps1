$ErrorActionPreference = "Stop"

Write-Host "=== WSAC Windows x64 Release Build Pipeline ===" -ForegroundColor Cyan

flutter pub get
flutter analyze --no-pub
flutter test
flutter build windows --release

$releaseSrc = "build\windows\x64\runner\Release"
$distRoot   = "WASC\Windows-Release"
$distApp    = "$distRoot\WASC"

if (-not (Test-Path "$releaseSrc\wsac.exe")) {
    throw "Build output wsac.exe not found in $releaseSrc"
}

if (Test-Path $distApp) { Remove-Item -Recurse -Force $distApp }
New-Item -ItemType Directory -Path $distApp -Force | Out-Null

# Copy complete runtime bundle (exe + flutter_windows.dll + plugin DLLs + data/)
Copy-Item -Path "$releaseSrc\*" -Destination $distApp -Recurse -Force
Copy-Item -Path "installer\README.txt" -Destination $distRoot -Force
Copy-Item -Path "installer\VERSION.txt" -Destination $distRoot -Force

Write-Host "Portable distribution created at: $distApp" -ForegroundColor Green

$iscc = Get-Command iscc -ErrorAction SilentlyContinue
if (-not $iscc) {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) {
            $iscc = @{ Source = $c }
            break
        }
    }
}
if ($iscc) {
    & $iscc.Source "installer\wsac_installer.iss"
    Write-Host "Installer EXE created in: $distRoot" -ForegroundColor Green
} else {
    Write-Host "Inno Setup 6 not found — portable bundle is ready; install Inno Setup 6 to build the installer EXE." -ForegroundColor Yellow
}
