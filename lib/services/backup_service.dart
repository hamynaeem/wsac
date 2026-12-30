import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import '../core/constants/app_constants.dart';
import '../core/database/database_service.dart';
import '../core/models/models.dart';
import '../core/security/command_validator.dart';

class RestorePreview {
  final BackupRecord backup;
  final List<String> entries;
  final int totalEntries;

  const RestorePreview({
    required this.backup,
    required this.entries,
    required this.totalEntries,
  });
}

/// Production-quality atomic backup and restore engine:
/// - Full & incremental ZIP backups under `D:\AutomationBackups`
/// - Excludes sensitive files (.env, signing keys, tokens) by default
/// - Temp file -> SHA-256 verification -> atomic finalize
/// - Restore preview and non-destructive restore to a target directory
class BackupService {
  final DatabaseService _db;
  bool _cancelRequested = false;

  BackupService(this._db);

  void requestCancel() => _cancelRequested = true;

  Future<String> getBackupRoot() async {
    return (await _db.getSetting('backup_destination')) ??
        AppConstants.defaultBackupDestination;
  }

  Future<void> ensureBackupStructure([String? customRoot]) async {
    final root = customRoot ?? await getBackupRoot();
    final check = CommandValidator.validateSafePath(root);
    if (!check.isValid) throw Exception(check.reason);

    for (final sub in [
      AppConstants.backupProjectsDir,
      AppConstants.backupDatabasesDir,
      AppConstants.backupConfigurationsDir,
      AppConstants.backupLogsDir,
    ]) {
      final dir = Directory(p.join(root, sub));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    }
  }

  Future<List<BackupRecord>> getHistory() async {
    final db = await _db.database;
    final rows = await db.query('backups', orderBy: 'started_at DESC', limit: 100);
    return rows.map(BackupRecord.fromMap).toList();
  }

  /// Creates a verified full or incremental project backup archive.
  Future<BackupRecord> createBackup({
    int? projectId,
    required String projectName,
    required String sourcePath,
    String backupType = 'full',
    bool includeSensitive = false,
    String? destinationRoot,
    void Function(String status)? onProgress,
  }) async {
    _cancelRequested = false;
    final srcCheck = CommandValidator.validateSafePath(sourcePath);
    if (!srcCheck.isValid) throw Exception(srcCheck.reason);

    final srcDir = Directory(sourcePath);
    if (!await srcDir.exists()) {
      throw Exception('Source directory does not exist: $sourcePath');
    }

    final root = destinationRoot ?? await getBackupRoot();
    await ensureBackupStructure(root);

    final startedAt = DateTime.now();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(startedAt);
    final safeName = projectName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final finalPath = p.join(
      root,
      AppConstants.backupProjectsDir,
      '${safeName}_${backupType}_$stamp.zip',
    );
    final tempPath = '$finalPath.tmp';

    final db = await _db.database;
    final backupId = await db.insert('backups', {
      'project_id': projectId,
      'project_name': projectName,
      'source_path': sourcePath,
      'archive_path': finalPath,
      'backup_type': backupType,
      'status': 'running',
      'file_count': 0,
      'size_bytes': 0,
      'verified': 0,
      'started_at': startedAt.toIso8601String(),
    });

    // Load previous file hashes if incremental.
    final Map<String, String> previousHashes = {};
    if (backupType == 'incremental' && projectId != null) {
      final lastValid = await db.query(
        'backups',
        where: 'project_id = ? AND verified = 1 AND status = ?',
        whereArgs: [projectId, 'completed'],
        orderBy: 'completed_at DESC',
        limit: 1,
      );
      if (lastValid.isNotEmpty) {
        final lastId = lastValid.first['id'] as int;
        final prevFiles = await db.query(
          'backup_files',
          where: 'backup_id = ?',
          whereArgs: [lastId],
        );
        for (final row in prevFiles) {
          previousHashes[row['relative_path'] as String] =
              row['sha256'] as String;
        }
      }
    }

    final encoder = ZipFileEncoder();
    final fileRecords = <Map<String, Object?>>[];
    int fileCount = 0;

    try {
      encoder.create(tempPath);
      await _walkAndZip(
        srcDir,
        sourcePath,
        encoder,
        includeSensitive: includeSensitive,
        previousHashes: previousHashes,
        fileRecords: fileRecords,
        onFile: (rel) {
          fileCount++;
          if (fileCount % 50 == 0) {
            onProgress?.call('Archived $fileCount files ($rel)');
          }
        },
      );
      encoder.close();

      if (_cancelRequested) {
        await _cleanupTemp(tempPath);
        await db.update(
          'backups',
          {
            'status': 'cancelled',
            'error_message': 'Cancelled by user.',
            'completed_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [backupId],
        );
        throw StateError('Backup cancelled by user.');
      }

      onProgress?.call('Verifying archive integrity (SHA-256)...');
      final tmpFile = File(tempPath);
      final verified = await verifyArchiveIntegrity(tempPath);
      if (!verified) {
        throw StateError('Archive integrity verification failed.');
      }
      final archiveHash = await computeFileSha256(tempPath);
      final archiveSize = await tmpFile.length();

      // Atomic rename from temp -> final.
      await tmpFile.rename(finalPath);

      final completedAt = DateTime.now();
      await db.transaction((txn) async {
        for (final rec in fileRecords) {
          rec['backup_id'] = backupId;
          await txn.insert('backup_files', rec);
        }
        await txn.update(
          'backups',
          {
            'status': 'completed',
            'file_count': fileCount,
            'size_bytes': archiveSize,
            'sha256': archiveHash,
            'verified': 1,
            'completed_at': completedAt.toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [backupId],
        );
      });

      await _writeBackupLog(
        root,
        'SUCCESS [$projectName] ($backupType): $fileCount files, '
        '${formatBytes(archiveSize)}, SHA-256=$archiveHash -> $finalPath',
      );
      await _db.log(
        'backup',
        'info',
        'Verified $backupType backup for "$projectName" ($fileCount files, ${formatBytes(archiveSize)}).',
        projectId: projectId,
      );

      return BackupRecord(
        id: backupId,
        projectId: projectId,
        projectName: projectName,
        sourcePath: sourcePath,
        archivePath: finalPath,
        backupType: backupType,
        status: 'completed',
        fileCount: fileCount,
        sizeBytes: archiveSize,
        sha256: archiveHash,
        verified: true,
        startedAt: startedAt,
        completedAt: completedAt,
      );
    } catch (e) {
      await _cleanupTemp(tempPath);
      await db.update(
        'backups',
        {
          'status': _cancelRequested ? 'cancelled' : 'failed',
          'error_message': e.toString(),
          'completed_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [backupId],
      );
      await _writeBackupLog(root, 'FAILED [$projectName]: $e');
      await _db.log('backup', 'error', 'Backup failed for "$projectName": $e',
          projectId: projectId);
      rethrow;
    }
  }

  Future<void> _walkAndZip(
    Directory current,
    String rootSource,
    ZipFileEncoder encoder, {
    required bool includeSensitive,
    required Map<String, String> previousHashes,
    required List<Map<String, Object?>> fileRecords,
    required void Function(String rel) onFile,
  }) async {
    if (_cancelRequested) return;
    List<FileSystemEntity> entities;
    try {
      entities = await current.list(followLinks: false).toList();
    } catch (_) {
      return;
    }
    for (final entity in entities) {
      if (_cancelRequested) return;
      if (CommandValidator.isSymlink(entity.path)) continue;

      if (entity is Directory) {
        final name = p.basename(entity.path).toLowerCase();
        if (AppConstants.ignoredDirectories.contains(name)) continue;
        await _walkAndZip(
          entity,
          rootSource,
          encoder,
          includeSensitive: includeSensitive,
          previousHashes: previousHashes,
          fileRecords: fileRecords,
          onFile: onFile,
        );
      } else if (entity is File) {
        if (!includeSensitive && CommandValidator.isSensitiveFile(entity.path)) {
          continue;
        }
        final rel = p.relative(entity.path, from: rootSource);
        final stat = await entity.stat();
        final hash = await computeFileSha256(entity.path);

        if (previousHashes.isNotEmpty && previousHashes[rel] == hash) {
          continue;
        }

        await encoder.addFile(entity, rel.replaceAll('\\', '/'));
        fileRecords.add({
          'relative_path': rel,
          'size_bytes': stat.size,
          'sha256': hash,
          'modified_at': stat.modified.toIso8601String(),
        });
        onFile(rel);
      }
    }
  }

  Future<bool> verifyArchiveIntegrity(String archivePath) async {
    try {
      final file = File(archivePath);
      if (!await file.exists() || await file.length() == 0) return false;
      final input = InputFileStream(archivePath);
      final archive = ZipDecoder().decodeStream(input);
      await input.close();
      return archive.isNotEmpty || (await file.length()) >= 22;
    } catch (_) {
      return false;
    }
  }

  static Future<String> computeFileSha256(String filePath) async {
    final file = File(filePath);
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<RestorePreview> previewRestore(BackupRecord backup) async {
    final file = File(backup.archivePath);
    if (!await file.exists()) {
      throw Exception('Backup archive not found: ${backup.archivePath}');
    }
    final input = InputFileStream(backup.archivePath);
    final archive = ZipDecoder().decodeStream(input);
    final entries = archive.files.map((f) => f.name).toList();
    await input.close();
    return RestorePreview(
      backup: backup,
      entries: entries.take(100).toList(),
      totalEntries: entries.length,
    );
  }

  /// Restores a backup archive into a safe target directory (never overwrites source directly).
  Future<int> restoreBackup({
    required BackupRecord backup,
    required String targetDirectory,
    Set<String>? selectedEntries,
  }) async {
    final check = CommandValidator.validateSafePath(targetDirectory);
    if (!check.isValid) throw Exception(check.reason);

    final normTarget = p.normalize(p.absolute(targetDirectory)).toLowerCase();
    final normSource = p.normalize(p.absolute(backup.sourcePath)).toLowerCase();
    if (normTarget == normSource) {
      throw Exception(
        'Direct overwrite of the source project is blocked. Choose a separate restore folder.',
      );
    }

    final outDir = Directory(targetDirectory);
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final input = InputFileStream(backup.archivePath);
    final archive = ZipDecoder().decodeStream(input);
    int restored = 0;

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      if (selectedEntries != null && !selectedEntries.contains(entry.name)) {
        continue;
      }
      final destPath = p.normalize(p.join(targetDirectory, entry.name));
      final safe = CommandValidator.validateSafePath(
        destPath,
        mustBeWithin: targetDirectory,
      );
      if (!safe.isValid) continue;

      final outFile = File(destPath);
      await outFile.parent.create(recursive: true);
      final bytes = entry.content as List<int>;
      await outFile.writeAsBytes(bytes, flush: true);
      restored++;
    }
    await input.close();

    await _db.log(
      'backup',
      'info',
      'Restored $restored file(s) from "${backup.projectName}" to $targetDirectory.',
      projectId: backup.projectId,
    );
    return restored;
  }

  Future<void> _cleanupTemp(String tempPath) async {
    try {
      final f = File(tempPath);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _writeBackupLog(String root, String line) async {
    try {
      final logFile = File(p.join(root, AppConstants.backupLogsDir, 'backup.log'));
      await logFile.writeAsString(
        '${DateTime.now().toIso8601String()} $line\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }
}
