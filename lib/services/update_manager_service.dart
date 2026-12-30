import 'dart:io';
import '../core/database/database_service.dart';
import '../core/models/models.dart';

class ToolSpec {
  final String name;
  final String executable;
  final List<String> versionArgs;
  final String updateHint;

  const ToolSpec(this.name, this.executable, this.versionArgs, this.updateHint);
}

/// Detects installed developer tool versions and records them in SQLite.
/// Never silently upgrades SDKs; provides documented update methods only.
class UpdateManagerService {
  final DatabaseService _db;

  UpdateManagerService(this._db);

  static const List<ToolSpec> tools = [
    ToolSpec('Flutter', 'flutter', ['--version'], 'flutter upgrade (manual approval)'),
    ToolSpec('Dart', 'dart', ['--version'], 'Updated with Flutter SDK'),
    ToolSpec('Node.js', 'node', ['--version'], 'winget upgrade OpenJS.NodeJS.LTS'),
    ToolSpec('npm', 'npm', ['--version'], 'npm install -g npm@latest'),
    ToolSpec('Angular CLI', 'ng', ['version'], 'npm install -g @angular/cli@latest'),
    ToolSpec('Git', 'git', ['--version'], 'winget upgrade Git.Git'),
    ToolSpec('PHP', 'php', ['--version'], 'Update via XAMPP / winget'),
    ToolSpec('Composer', 'composer', ['--version'], 'composer self-update'),
    ToolSpec('Python', 'python', ['--version'], 'winget upgrade Python.Python.3.12'),
    ToolSpec('Java (JDK)', 'java', ['-version'], 'winget upgrade EclipseAdoptium.Temurin.21.JDK'),
    ToolSpec('Docker', 'docker', ['--version'], 'Docker Desktop updater'),
  ];

  Future<List<SoftwareToolInfo>> getInventory() async {
    final db = await _db.database;
    final rows = await db.query('software_inventory', orderBy: 'tool_name ASC');
    return rows.map(SoftwareToolInfo.fromMap).toList();
  }

  Future<List<SoftwareToolInfo>> scanInstalledTools() async {
    final db = await _db.database;
    final results = <SoftwareToolInfo>[];

    for (final spec in tools) {
      final whereRes = await Process.run('where', [spec.executable]).catchError(
        (_) => ProcessResult(0, 1, '', ''),
      );
      final execPath = whereRes.exitCode == 0
          ? (whereRes.stdout as String).trim().split('\n').first.trim()
          : null;

      String? version;
      String status = execPath != null ? 'installed' : 'missing';

      if (execPath != null) {
        try {
          final verRes = await Process.run(
            spec.executable,
            spec.versionArgs,
            runInShell: Platform.isWindows &&
                (execPath.endsWith('.bat') || execPath.endsWith('.cmd') || execPath.endsWith('.ps1')),
          ).timeout(const Duration(seconds: 10));

          final combined = '${verRes.stdout}\n${verRes.stderr}'.trim();
          version = _extractFirstLine(combined, spec.name);
        } catch (_) {
          version = 'Detected (version check timed out)';
        }
      }

      final now = DateTime.now();
      final info = SoftwareToolInfo(
        toolName: spec.name,
        installedVersion: version,
        executablePath: execPath,
        status: status,
        compatibilityNote: spec.updateHint,
        lastCheckedAt: now,
      );
      results.add(info);

      await db.execute('''
        INSERT INTO software_inventory (tool_name, installed_version, executable_path, status, compatibility_note, last_checked_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(tool_name) DO UPDATE SET
          installed_version = excluded.installed_version,
          executable_path = excluded.executable_path,
          status = excluded.status,
          compatibility_note = excluded.compatibility_note,
          last_checked_at = excluded.last_checked_at
      ''', [
        info.toolName,
        info.installedVersion,
        info.executablePath,
        info.status,
        info.compatibilityNote,
        now.toIso8601String(),
      ]);
    }

    await _db.log(
      'updates',
      'info',
      'Scanned ${results.length} developer tools (${results.where((t) => t.status == "installed").length} installed).',
    );
    return results;
  }

  String _extractFirstLine(String output, String toolName) {
    final lines = output
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return 'unknown';
    if (toolName == 'Angular CLI') {
      final match = lines.firstWhere(
        (l) => l.toLowerCase().contains('angular cli'),
        orElse: () => lines.first,
      );
      return match;
    }
    return lines.first.length > 80 ? '${lines.first.substring(0, 80)}...' : lines.first;
  }
}
