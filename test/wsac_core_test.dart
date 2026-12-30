import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wsac/core/database/database_service.dart';
import 'package:wsac/core/errors/app_error.dart';
import 'package:wsac/core/security/command_validator.dart';
import 'package:wsac/core/tasks/task_manager.dart';
import 'package:wsac/services/discovery_service.dart';
import 'package:wsac/services/file_manager_service.dart';
import 'package:wsac/services/github_service.dart';

void main() {
  group('CommandValidator', () {
    test('allows approved executables and blocks unknown shells', () {
      expect(CommandValidator.validateExecutable('flutter').isValid, isTrue);
      expect(CommandValidator.validateExecutable('npm.cmd').isValid, isTrue);
      expect(CommandValidator.validateExecutable('git').isValid, isTrue);
      expect(CommandValidator.validateExecutable('powershell.exe').isValid, isFalse);
      expect(CommandValidator.validateExecutable('cmd.exe').isValid, isFalse);
      expect(CommandValidator.validateExecutable('flutter;rm').isValid, isFalse);
    });

    test('blocks command chaining operators in arguments', () {
      expect(CommandValidator.validateArguments(['pub', 'get']).isValid, isTrue);
      expect(CommandValidator.validateArguments(['build', '&&', 'del']).isValid, isFalse);
      expect(CommandValidator.validateArguments(['a||b']).isValid, isFalse);
    });

    test('blocks Windows system directories and path traversal', () {
      expect(CommandValidator.validateSafePath(r'C:\Windows\System32').isValid, isFalse);
      expect(CommandValidator.validateSafePath(r'C:\Program Files\Test').isValid, isFalse);
      expect(CommandValidator.validateSafePath(r'E:\Flutter\medibook').isValid, isTrue);
      expect(
        CommandValidator.validateSafePath(
          r'E:\Other\file.txt',
          mustBeWithin: r'E:\Flutter',
        ).isValid,
        isFalse,
      );
    });

    test('detects sensitive files accurately', () {
      expect(CommandValidator.isSensitiveFile(r'E:\app\.env'), isTrue);
      expect(CommandValidator.isSensitiveFile(r'E:\app\.env.local'), isTrue);
      expect(CommandValidator.isSensitiveFile(r'E:\app\.env.example'), isFalse);
      expect(CommandValidator.isSensitiveFile(r'E:\app\upload.jks'), isTrue);
      expect(CommandValidator.isSensitiveFile(r'E:\app\server.pem'), isTrue);
      expect(CommandValidator.isSensitiveFile(r'E:\app\main.dart'), isFalse);
    });

    test('redacts tokens and passwords from logs', () {
      const raw = 'token=supersecret123 ghp_1234567890abcdefghijklmnop';
      final redacted = CommandValidator.redactSecrets(raw);
      expect(redacted.contains('supersecret123'), isFalse);
      expect(redacted.contains('ghp_1234567890'), isFalse);
      expect(redacted.contains('[REDACTED]'), isTrue);
    });
  });

  group('DiscoveryService', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('wsac_discovery_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('detects Flutter project', () {
      File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync(
        'name: demo\nversion: 1.2.3+4\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      Directory(p.join(tempDir.path, 'lib')).createSync();
      File(p.join(tempDir.path, 'lib', 'main.dart')).writeAsStringSync('');
      final res = DiscoveryService.detectProjectInDirectory(tempDir.path);
      expect(res, isNotNull);
      expect(res!.technology, 'Flutter');
      expect(res.frameworkVersion, '1.2.3+4');
      expect(res.confidence, greaterThanOrEqualTo(0.85));
    });

    test('detects Angular project', () {
      File(p.join(tempDir.path, 'angular.json')).writeAsStringSync('{}');
      File(p.join(tempDir.path, 'package.json')).writeAsStringSync(
        '{"dependencies":{"@angular/core":"^22.0.0"}}',
      );
      final res = DiscoveryService.detectProjectInDirectory(tempDir.path);
      expect(res, isNotNull);
      expect(res!.technology, 'Angular');
      expect(res.frameworkVersion, '^22.0.0');
    });

    test('detects Laravel project', () {
      File(p.join(tempDir.path, 'artisan')).writeAsStringSync('');
      File(p.join(tempDir.path, 'composer.json')).writeAsStringSync(
        '{"require":{"laravel/framework":"^11.0"}}',
      );
      final res = DiscoveryService.detectProjectInDirectory(tempDir.path);
      expect(res, isNotNull);
      expect(res!.technology, 'Laravel');
      expect(res.frameworkVersion, '^11.0');
    });

    test('detects FastAPI project', () {
      File(p.join(tempDir.path, 'requirements.txt')).writeAsStringSync('fastapi\nuvicorn\n');
      File(p.join(tempDir.path, 'main.py')).writeAsStringSync('from fastapi import FastAPI');
      final res = DiscoveryService.detectProjectInDirectory(tempDir.path);
      expect(res, isNotNull);
      expect(res!.technology, 'FastAPI');
    });
  });

  group('FileManager & GitHub helpers', () {
    test('classifies file extensions properly', () {
      expect(FileManagerService.classifyExtension('report.pdf'), 'Documents');
      expect(FileManagerService.classifyExtension('photo.PNG'), 'Images');
      expect(FileManagerService.classifyExtension('demo.mp4'), 'Videos');
      expect(FileManagerService.classifyExtension('backup.zip'), 'Archives');
      expect(FileManagerService.classifyExtension('setup.exe'), 'Installers');
      expect(FileManagerService.classifyExtension('misc.xyz'), 'Other');
    });

    test('parses GitHub remote URLs', () {
      expect(
        GitHubService.parseGitHubRemote('https://github.com/acme/wsac.git'),
        ('acme', 'wsac'),
      );
      expect(
        GitHubService.parseGitHubRemote('git@github.com:acme/fastbite.git'),
        ('acme', 'fastbite'),
      );
    });
  });

  group('Database Migrations', () {
    test('creates all 17 required SQLite tables', () async {
      final tempDir = Directory.systemTemp.createTempSync('wsac_db_');
      final dbPath = p.join(tempDir.path, 'test.db');
      final svc = DatabaseService();
      final db = await svc.openDatabaseWithPath(dbPath);
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
      );
      final tables = rows.map((r) => r['name'] as String).toSet();

      const expected = {
        'projects',
        'project_commands',
        'project_services',
        'backup_jobs',
        'backups',
        'backup_files',
        'build_history',
        'github_repositories',
        'github_releases',
        'system_snapshots',
        'software_inventory',
        'update_history',
        'automation_tasks',
        'automation_logs',
        'file_operations',
        'ai_conversations',
        'app_settings',
      };
      expect(tables.containsAll(expected), isTrue);

      await svc.close();
      tempDir.deleteSync(recursive: true);
    });

    test('verifies SQLite integrity and creates safety backup copy', () async {
      final tempDir = Directory.systemTemp.createTempSync('wsac_db_bak_');
      final dbPath = p.join(tempDir.path, 'prod.db');
      final svc = DatabaseService();
      await svc.openDatabaseWithPath(dbPath);
      expect(await svc.verifyIntegrity(), isTrue);
      final bakPath = await svc.backupDatabaseFile(dbPath);
      expect(bakPath, isNotNull);
      expect(File(bakPath!).existsSync(), isTrue);
      await svc.close();
      tempDir.deleteSync(recursive: true);
    });
  });

  group('AppError & TaskManager', () {
    test('categorizes permission and timeout exceptions cleanly', () {
      final perm = AppError.fromException(
        Exception('Access is denied'),
        module: 'backup',
        operation: 'copy',
      );
      expect(perm.category, ErrorCategory.permission);

      final to = AppError.fromException(
        Exception('Operation timeout'),
        module: 'apk',
        operation: 'build',
      );
      expect(to.category, ErrorCategory.timeout);
    });

    test('prevents duplicate concurrent tasks with the same key', () async {
      final mgr = TaskManager();
      final future1 = mgr.runExclusive(
        key: 'backup:1',
        name: 'Backup Test',
        module: 'backup',
        action: (report) async {
          report(0.5);
          await Future.delayed(const Duration(milliseconds: 50));
          return 'ok';
        },
      );
      expect(mgr.isKeyRunning('backup:1'), isTrue);
      await expectLater(
        () => mgr.runExclusive(
          key: 'backup:1',
          name: 'Duplicate Backup',
          module: 'backup',
          action: (_) async => 'dup',
        ),
        throwsA(isA<AppError>()),
      );
      expect(await future1, 'ok');
      expect(mgr.isKeyRunning('backup:1'), isFalse);
      expect(mgr.tasks.first.status, ManagedTaskStatus.completed);
      mgr.dispose();
    });
  });
}
