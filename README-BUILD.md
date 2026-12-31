# WASC — Windows Production Build & Installer Guide

No Visual Studio Code is required. Everything runs from **Windows PowerShell**.

## Required Software
- **Flutter SDK (stable)** + Dart SDK
- **Visual Studio 2022 Build Tools** with **Desktop development with C++** (includes `cl.exe`, `MSBuild`, `CMake`, and Windows 10/11 SDK)
- **Inno Setup 6** (`ISCC.exe`)

## First-Time Setup
1. **Visual Studio 2022 Build Tools** (recommended on a drive with > 20 GB free, e.g. `D:\VSBuildTools`):
   ```powershell
   Start-Process "C:\Program Files (x86)\Microsoft Visual Studio\Installer\setup.exe" -Verb RunAs
   ```
   Check **Desktop development with C++** and install.
2. **Inno Setup 6** (user-scope, no Admin required):
   ```powershell
   winget install --id JRSoftware.InnoSetup --scope user
   ```

## One-Command Production Build
```powershell
Set-Location E:\WindowsAutomationCenter
.\scripts\build-all.ps1
```

Optional flags:
- `-SkipClean` — faster rebuild without `flutter clean`
- `-SkipTests` — skip `flutter test` during quick packaging

## Individual Scripts
- `.\scripts\check-environment.ps1` — verify all build tools & disk space
- `.\scripts\build-release.ps1` — clean, restore, analyze, test, and build Windows x64 Release
- `.\scripts\verify-build.ps1` — verify EXE, `flutter_windows.dll`, plugin DLLs, and `data\`
- `.\scripts\create-installer.ps1` — compile `installer\WASC-Setup.iss` with Inno Setup 6

## Output Files
- `dist\WASC-Setup-1.0.0.exe` — LZMA2-compressed x64 Windows installer
- `dist\build-report.txt` — timestamped build log & verification report

## Updating Version
Update `version: X.Y.Z+BUILD` in `pubspec.yaml`. `create-installer.ps1` automatically reads the version and names the installer `WASC-Setup-X.Y.Z.exe`.

## Data Preservation & Silent Install
- Upgrades and uninstalls **preserve** `%APPDATA%` (SQLite DB + DPAPI vault) and `D:\AutomationBackups`.
- Silent install: `WASC-Setup-1.0.0.exe /VERYSILENT /NORESTART`

## Troubleshooting
- **`exit code 1603` on quiet winget VS install:** Run the Visual Studio Installer UI as Administrator and install onto `D:\VSBuildTools` (especially when `C:\` has < 15 GB free).
- **`Inno Setup 6 not found`:** Re-open PowerShell after installing via `winget`, or verify `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` exists.
