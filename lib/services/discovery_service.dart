import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yaml/yaml.dart';
import '../core/constants/app_constants.dart';
import '../core/database/database_service.dart';
import '../core/models/models.dart';
import '../core/security/command_validator.dart';

class DetectionResult {
  final String technology;
  final String? frameworkVersion;
  final double confidence;
  final List<String> evidence;
  final List<DetectedCommand> suggestedCommands;

  const DetectionResult({
    required this.technology,
    this.frameworkVersion,
    required this.confidence,
    required this.evidence,
    this.suggestedCommands = const [],
  });
}

class DetectedCommand {
  final String label;
  final String command;
  final String category;

  const DetectedCommand(this.label, this.command, this.category);
}

/// Real project discovery engine scanning configured roots (including nested
/// monorepo sub-projects) without modifying any discovered directory.
class DiscoveryService {
  final DatabaseService _db;

  DiscoveryService(this._db);

  Future<List<ProjectRecord>> getAllProjects() async {
    final db = await _db.database;
    final rows = await db.query('projects', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(ProjectRecord.fromMap).toList();
  }

  Future<List<String>> getScanRoots() async {
    final raw = await _db.getSetting('scan_roots');
    if (raw == null || raw.trim().isEmpty) return AppConstants.defaultScanRoots;
    return raw
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<void> setScanRoots(List<String> roots) async {
    await _db.setSetting('scan_roots', roots.join('\n'));
  }

  /// Scans all configured roots and saves discovered projects to SQLite.
  Future<int> scanAll({void Function(String status)? onProgress}) async {
    final roots = await getScanRoots();
    final depthStr = await _db.getSetting('max_scan_depth');
    final maxDepth = int.tryParse(depthStr ?? '') ?? AppConstants.defaultMaxScanDepth;

    final seenPaths = <String>{};
    final discovered = <(ProjectRecord record, List<DetectedCommand> cmds)>[];

    for (final root in roots) {
      final pathCheck = CommandValidator.validateSafePath(root);
      if (!pathCheck.isValid) {
        await _db.log('discovery', 'warn', 'Skipped protected root: $root');
        continue;
      }
      final dir = Directory(root);
      if (!await dir.exists()) {
        await _db.log('discovery', 'warn', 'Scan root not found: $root');
        continue;
      }
      onProgress?.call('Scanning $root ...');
      await _scanDir(dir, 0, maxDepth, null, seenPaths, discovered, onProgress);
    }

    final db = await _db.database;
    var count = 0;

    await db.transaction((txn) async {
      for (final item in discovered) {
        final rec = item.$1;
        final existing = await txn.query(
          'projects',
          where: 'path = ?',
          whereArgs: [rec.path],
          limit: 1,
        );

        int projectId;
        if (existing.isEmpty) {
          projectId = await txn.insert('projects', rec.toMap());
          count++;
        } else {
          projectId = existing.first['id'] as int;
          final isManual = (existing.first['manual_override'] as int? ?? 0) == 1;
          await txn.update(
            'projects',
            {
              'name': rec.name,
              if (!isManual) 'technology': rec.technology,
              if (!isManual) 'framework_version': rec.frameworkVersion,
              'git_branch': rec.gitBranch,
              'git_remote': rec.gitRemote,
              'has_git': rec.hasGit ? 1 : 0,
              'confidence': rec.confidence,
              'evidence': jsonEncode(rec.evidence),
              'parent_path': rec.parentPath,
              'last_scan_at': rec.lastScanAt.toIso8601String(),
              'updated_at': DateTime.now().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [projectId],
          );
          count++;
        }

        // Propose detected commands as NOT approved (approval-gated).
        for (final cmd in item.$2) {
          final existingCmd = await txn.query(
            'project_commands',
            where: 'project_id = ? AND command = ?',
            whereArgs: [projectId, cmd.command],
            limit: 1,
          );
          if (existingCmd.isEmpty) {
            await txn.insert('project_commands', {
              'project_id': projectId,
              'label': cmd.label,
              'command': cmd.command,
              'working_dir': rec.path,
              'category': cmd.category,
              'approved': 0,
              'source': 'detected',
              'created_at': DateTime.now().toIso8601String(),
            });
          }
        }
      }
    });

    await _db.log(
      'discovery',
      'info',
      'Scan complete: $count project(s) indexed across ${roots.length} root(s).',
    );
    return count;
  }

  Future<void> _scanDir(
    Directory dir,
    int depth,
    int maxDepth,
    String? parentProjectPath,
    Set<String> seenPaths,
    List<(ProjectRecord, List<DetectedCommand>)> out,
    void Function(String)? onProgress,
  ) async {
    if (depth > maxDepth) return;
    final normPath = p.normalize(dir.path).toLowerCase();
    if (seenPaths.contains(normPath)) return;
    if (CommandValidator.isSymlink(dir.path)) return;

    final base = p.basename(dir.path).toLowerCase();
    if (depth > 0 && AppConstants.ignoredDirectories.contains(base)) return;

    final detection = detectProjectInDirectory(dir.path);
    String? nextParent = parentProjectPath;

    if (detection != null) {
      seenPaths.add(normPath);
      final gitInfo = await _readGitInfo(dir.path);
      final rec = ProjectRecord(
        name: p.basename(dir.path),
        path: p.normalize(dir.path),
        parentPath: parentProjectPath,
        technology: detection.technology,
        frameworkVersion: detection.frameworkVersion,
        gitBranch: gitInfo.$2,
        gitRemote: gitInfo.$3,
        hasGit: gitInfo.$1,
        confidence: detection.confidence,
        evidence: detection.evidence,
        lastScanAt: DateTime.now(),
      );
      out.add((rec, detection.suggestedCommands));
      nextParent = p.normalize(dir.path);
      onProgress?.call('Found ${detection.technology}: ${rec.name}');
    }

    if (depth == maxDepth) return;

    List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (_) {
      return;
    }

    for (final entity in entries) {
      if (entity is Directory) {
        final name = p.basename(entity.path).toLowerCase();
        if (AppConstants.ignoredDirectories.contains(name)) continue;
        // If already inside a detected project, only inspect common sub-project containers
        if (detection != null) {
          const monorepoSubs = {
            'backend',
            'frontend',
            'laravel_sync',
            'api',
            'server',
            'client',
            'app',
            'apps',
            'admin',
            'web',
            'mobile',
          };
          if (!monorepoSubs.contains(name)) continue;
        }
        await _scanDir(
          entity,
          depth + 1,
          maxDepth,
          nextParent,
          seenPaths,
          out,
          onProgress,
        );
      }
    }
  }

  /// Pure synchronous project classifier (easy to unit test with temp dirs).
  static DetectionResult? detectProjectInDirectory(String dirPath) {
    final evidence = <String>[];

    bool exists(String rel) =>
        File(p.join(dirPath, rel)).existsSync() ||
        Directory(p.join(dirPath, rel)).existsSync();

    String? readText(String rel) {
      try {
        final f = File(p.join(dirPath, rel));
        if (!f.existsSync()) return null;
        return f.readAsStringSync();
      } catch (_) {
        return null;
      }
    }

    // 1. Flutter
    if (exists('pubspec.yaml')) {
      evidence.add('pubspec.yaml');
      double conf = 0.65;
      String? version;
      if (exists(p.join('lib', 'main.dart'))) {
        evidence.add('lib/main.dart');
        conf += 0.20;
      }
      if (exists('android')) {
        evidence.add('android/');
        conf += 0.10;
      }
      final content = readText('pubspec.yaml');
      if (content != null) {
        try {
          final doc = loadYaml(content);
          if (doc is YamlMap) {
            version = doc['version']?.toString();
            if (doc['dependencies'] is YamlMap &&
                (doc['dependencies'] as YamlMap).containsKey('flutter')) {
              evidence.add('dependency: flutter');
              conf += 0.05;
            }
          }
        } catch (_) {}
      }
      return DetectionResult(
        technology: 'Flutter',
        frameworkVersion: version,
        confidence: conf.clamp(0.0, 1.0),
        evidence: evidence,
        suggestedCommands: const [
          DetectedCommand('Pub Get', 'flutter pub get', 'dependencies'),
          DetectedCommand('Analyze', 'flutter analyze', 'quality'),
          DetectedCommand('Run Tests', 'flutter test', 'test'),
          DetectedCommand('Build Debug APK', 'flutter build apk --debug', 'build'),
          DetectedCommand('Build Release APK', 'flutter build apk --release', 'build'),
        ],
      );
    }

    // 2. Angular
    if (exists('angular.json') && exists('package.json')) {
      evidence.add('angular.json');
      evidence.add('package.json');
      if (exists('src')) evidence.add('src/');
      final pkg = readText('package.json');
      String? version;
      if (pkg != null) {
        try {
          final json = jsonDecode(pkg) as Map<String, dynamic>;
          final deps = (json['dependencies'] as Map?) ?? {};
          version = deps['@angular/core']?.toString();
        } catch (_) {}
      }
      return DetectionResult(
        technology: 'Angular',
        frameworkVersion: version,
        confidence: 0.96,
        evidence: evidence,
        suggestedCommands: const [
          DetectedCommand('Install Dependencies', 'npm install', 'dependencies'),
          DetectedCommand('Serve Dev', 'npm run start', 'backend'),
          DetectedCommand('Build Production', 'npm run build', 'build'),
        ],
      );
    }

    // 3. Laravel
    if (exists('artisan') && exists('composer.json')) {
      evidence.add('artisan');
      evidence.add('composer.json');
      if (exists('routes')) evidence.add('routes/');
      if (exists('.env.example')) evidence.add('.env.example');
      String? version;
      final comp = readText('composer.json');
      if (comp != null) {
        try {
          final json = jsonDecode(comp) as Map<String, dynamic>;
          final req = (json['require'] as Map?) ?? {};
          version = req['laravel/framework']?.toString();
        } catch (_) {}
      }
      return DetectionResult(
        technology: 'Laravel',
        frameworkVersion: version,
        confidence: 0.97,
        evidence: evidence,
        suggestedCommands: const [
          DetectedCommand('Composer Install', 'composer install', 'dependencies'),
          DetectedCommand('Serve Artisan', 'php artisan serve', 'backend'),
          DetectedCommand('Run Migrations', 'php artisan migrate', 'database'),
        ],
      );
    }

    // 4. Python / FastAPI
    if (exists('requirements.txt') || exists('pyproject.toml')) {
      final hasReq = exists('requirements.txt');
      if (hasReq) evidence.add('requirements.txt');
      if (exists('pyproject.toml')) evidence.add('pyproject.toml');
      if (exists('main.py')) evidence.add('main.py');

      final reqText = (readText('requirements.txt') ?? '').toLowerCase();
      final pyProj = (readText('pyproject.toml') ?? '').toLowerCase();
      final mainPy = (readText('main.py') ?? '').toLowerCase();
      final isFastApi = reqText.contains('fastapi') ||
          pyProj.contains('fastapi') ||
          mainPy.contains('fastapi');

      if (isFastApi) {
        evidence.add('FastAPI detected');
        return DetectionResult(
          technology: 'FastAPI',
          confidence: 0.94,
          evidence: evidence,
          suggestedCommands: const [
            DetectedCommand('Install Requirements',
                'python -m pip install -r requirements.txt', 'dependencies'),
            DetectedCommand('Start Uvicorn',
                'python -m uvicorn main:app --reload', 'backend'),
          ],
        );
      }
      return DetectionResult(
        technology: 'Python',
        confidence: 0.80,
        evidence: evidence,
        suggestedCommands: const [
          DetectedCommand('Install Requirements',
              'python -m pip install -r requirements.txt', 'dependencies'),
        ],
      );
    }

    // 5. Node.js
    if (exists('package.json')) {
      evidence.add('package.json');
      String? version;
      final pkg = readText('package.json');
      if (pkg != null) {
        try {
          final json = jsonDecode(pkg) as Map<String, dynamic>;
          version = json['version']?.toString();
        } catch (_) {}
      }
      return DetectionResult(
        technology: 'Node.js',
        frameworkVersion: version,
        confidence: 0.85,
        evidence: evidence,
        suggestedCommands: const [
          DetectedCommand('Install Dependencies', 'npm install', 'dependencies'),
          DetectedCommand('Start Server', 'npm run start', 'backend'),
        ],
      );
    }

    return null;
  }

  Future<(bool hasGit, String? branch, String? remote)> _readGitInfo(
    String dirPath,
  ) async {
    final gitDir = Directory(p.join(dirPath, '.git'));
    if (!await gitDir.exists()) return (false, null, null);
    String? branch;
    String? remote;
    try {
      final bRes = await Process.run(
        'git',
        ['rev-parse', '--abbrev-ref', 'HEAD'],
        workingDirectory: dirPath,
      );
      if (bRes.exitCode == 0) branch = (bRes.stdout as String).trim();
      final rRes = await Process.run(
        'git',
        ['config', '--get', 'remote.origin.url'],
        workingDirectory: dirPath,
      );
      if (rRes.exitCode == 0) remote = (rRes.stdout as String).trim();
    } catch (_) {}
    return (true, branch, remote);
  }

  Future<void> updateManualClassification({
    required int projectId,
    required String technology,
    String? frameworkVersion,
  }) async {
    final db = await _db.database;
    await db.update(
      'projects',
      {
        'technology': technology,
        'framework_version': frameworkVersion,
        'manual_override': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [projectId],
    );
    await _db.log(
      'discovery',
      'info',
      'Manual override applied: technology=$technology',
      projectId: projectId,
    );
  }

  Future<void> addCustomProject(String dirPath) async {
    final check = CommandValidator.validateSafePath(dirPath);
    if (!check.isValid) throw Exception(check.reason);
    final dir = Directory(dirPath);
    if (!await dir.exists()) throw Exception('Directory does not exist: $dirPath');

    final det = detectProjectInDirectory(dirPath);
    final gitInfo = await _readGitInfo(dirPath);
    final rec = ProjectRecord(
      name: p.basename(dirPath),
      path: p.normalize(dirPath),
      technology: det?.technology ?? 'Custom',
      frameworkVersion: det?.frameworkVersion,
      gitBranch: gitInfo.$2,
      gitRemote: gitInfo.$3,
      hasGit: gitInfo.$1,
      confidence: det?.confidence ?? 0.5,
      evidence: det?.evidence ?? ['Manual registration'],
      lastScanAt: DateTime.now(),
    );

    final db = await _db.database;
    await db.insert(
      'projects',
      rec.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
