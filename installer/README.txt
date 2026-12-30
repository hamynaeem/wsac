Windows Smart Automation Center (WSAC) — Release & Portable Guide
=================================================================

1. Running the Portable Version
-------------------------------
- Keep ALL files in the WASC folder together (wsac.exe, flutter_windows.dll,
  all plugin *.dll files, and the data\ subfolder).
- Do NOT copy only wsac.exe.
- Double-click wsac.exe to launch.
- User data (SQLite database, DPAPI-encrypted credentials, settings) is stored
  in your Windows user profile (%APPDATA%), never inside Program Files.

2. Requirements on Another Windows 10/11 PC
-------------------------------------------
- Windows 10 (64-bit) or Windows 11 (64-bit)
- Microsoft Visual C++ 2015–2022 Redistributable (x64)
- Optional tools (detected automatically if installed):
  Flutter, Dart, Node.js, npm, Angular CLI, Git, PHP, Composer, Python, Java, Docker.

3. Default Backups & Privacy
----------------------------
- Default backup location: D:\AutomationBackups
- Sensitive files (.env, signing keys, certificates, SSH keys, tokens) are
  excluded from backups and AI Desktop Search indexing by default.
- No API keys, GitHub tokens, or passwords are bundled with this release.

4. Uninstalling / Recovery
--------------------------
- Uninstalling WSAC removes only the application binaries.
- Your projects, SQLite database (%APPDATA%), and backups (D:\AutomationBackups)
  are preserved intact.
