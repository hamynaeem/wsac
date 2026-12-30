import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../core/constants/app_constants.dart';
import '../core/database/database_service.dart';
import '../core/security/command_validator.dart';

class PlannedFileMove {
  final String sourcePath;
  final String destinationPath;
  final String category;
  final int sizeBytes;

  const PlannedFileMove({
    required this.sourcePath,
    required this.destinationPath,
    required this.category,
    required this.sizeBytes,
  });
}

class DuplicateGroup {
  final String sha256;
  final int fileSize;
  final List<String> paths;

  const DuplicateGroup({
    required this.sha256,
    required this.fileSize,
    required this.paths,
  });
}

/// Safe file organizer with preview, collision avoidance, SHA-256 duplicate
/// detection, quarantine cleanup, and full undo support.
class FileManagerService {
  final DatabaseService _db;
  static const _uuid = Uuid();

  FileManagerService(this._db);

  static String getDefaultDownloadsPath() {
    final userProfile = Platform.environment['USERPROFILE'];
    if (userProfile != null) {
      final path = p.join(userProfile, 'Downloads');
      if (Directory(path).existsSync()) return path;
    }
    if (Directory(r'E:\Downloads').existsSync()) return r'E:\Downloads';
    return r'C:\Downloads';
  }

  static String classifyExtension(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    for (final entry in AppConstants.fileCategories.entries) {
      if (entry.value.contains(ext)) return entry.key;
    }
    return 'Other';
  }

  /// Generates a non-destructive preview of Downloads organization moves.
  Future<List<PlannedFileMove>> previewOrganize(String folderPath) async {
    final check = CommandValidator.validateSafePath(folderPath);
    if (!check.isValid) throw Exception(check.reason);

    final dir = Directory(folderPath);
    if (!await dir.exists()) return const [];

    final plans = <PlannedFileMove>[];
    final entries = await dir.list(followLinks: false).toList();

    for (final entity in entries) {
      if (entity is! File) continue;
      if (CommandValidator.isSymlink(entity.path)) continue;

      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;

      final category = classifyExtension(entity.path);
      final destDir = p.join(folderPath, category);
      final destPath = _uniquePath(destDir, name);
      final stat = await entity.stat();

      plans.add(PlannedFileMove(
        sourcePath: entity.path,
        destinationPath: destPath,
        category: category,
        sizeBytes: stat.size,
      ));
    }
    return plans;
  }

  /// Executes an approved list of file moves and records them for undo.
  Future<String> executeMoves(List<PlannedFileMove> moves) async {
    final batchId = _uuid.v4();
    final db = await _db.database;

    await db.transaction((txn) async {
      for (final move in moves) {
        final src = File(move.sourcePath);
        if (!await src.exists()) continue;

        final destFile = File(move.destinationPath);
        await destFile.parent.create(recursive: true);
        final finalDest = _uniquePath(
          destFile.parent.path,
          p.basename(move.destinationPath),
        );
        await src.rename(finalDest);

        await txn.insert('file_operations', {
          'batch_id': batchId,
          'operation_type': 'move',
          'source_path': move.sourcePath,
          'destination_path': finalDest,
          'size_bytes': move.sizeBytes,
          'status': 'completed',
          'undone': 0,
          'created_at': DateTime.now().toIso8601String(),
        });
      }
    });

    await _db.log(
      'file_manager',
      'info',
      'Organized ${moves.length} file(s) in batch $batchId.',
    );
    return batchId;
  }

  /// Undoes a previously executed batch of file moves.
  Future<int> undoBatch(String batchId) async {
    final db = await _db.database;
    final rows = await db.query(
      'file_operations',
      where: 'batch_id = ? AND undone = 0 AND operation_type = ?',
      whereArgs: [batchId, 'move'],
    );
    int restored = 0;

    for (final row in rows) {
      final src = row['source_path'] as String;
      final dest = row['destination_path'] as String?;
      if (dest == null) continue;
      final movedFile = File(dest);
      if (await movedFile.exists()) {
        await File(src).parent.create(recursive: true);
        await movedFile.rename(src);
        await db.update(
          'file_operations',
          {'undone': 1},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        restored++;
      }
    }
    await _db.log(
      'file_manager',
      'info',
      'Undid batch $batchId: restored $restored file(s).',
    );
    return restored;
  }

  /// Finds duplicate files inside a directory using size pre-grouping + SHA-256.
  Future<List<DuplicateGroup>> findDuplicates(String folderPath) async {
    final check = CommandValidator.validateSafePath(folderPath);
    if (!check.isValid) throw Exception(check.reason);

    final dir = Directory(folderPath);
    if (!await dir.exists()) return const [];

    final bySize = <int, List<String>>{};
    await for (final entity in dir.list(recursive: false, followLinks: false)) {
      if (entity is! File) continue;
      final size = await entity.length();
      if (size == 0) continue;
      bySize.putIfAbsent(size, () => []).add(entity.path);
    }

    final groups = <DuplicateGroup>[];
    for (final entry in bySize.entries) {
      if (entry.value.length < 2) continue;
      final byHash = <String, List<String>>{};
      for (final filePath in entry.value) {
        final digest = await sha256.bind(File(filePath).openRead()).first;
        byHash.putIfAbsent(digest.toString(), () => []).add(filePath);
      }
      for (final h in byHash.entries) {
        if (h.value.length >= 2) {
          groups.add(DuplicateGroup(
            sha256: h.key,
            fileSize: entry.key,
            paths: h.value,
          ));
        }
      }
    }
    return groups;
  }

  /// Finds large files (>= minBytes) directly in a directory.
  Future<List<Map<String, dynamic>>> findLargeFiles(
    String folderPath, {
    int minBytes = 50 * 1024 * 1024,
  }) async {
    final dir = Directory(folderPath);
    if (!await dir.exists()) return const [];
    final results = <Map<String, dynamic>>[];
    await for (final entity in dir.list(recursive: false, followLinks: false)) {
      if (entity is! File) continue;
      final size = await entity.length();
      if (size >= minBytes) {
        results.add({'path': entity.path, 'name': p.basename(entity.path), 'size': size});
      }
    }
    results.sort((a, b) => (b['size'] as int).compareTo(a['size'] as int));
    return results;
  }

  /// Moves a file to a quarantine directory instead of deleting permanently.
  Future<String> quarantineFile(String filePath, String baseDir) async {
    final check = CommandValidator.validateSafePath(filePath);
    if (!check.isValid) throw Exception(check.reason);

    final quarantineDir = p.join(baseDir, '_WSAC_Quarantine');
    await Directory(quarantineDir).create(recursive: true);
    final dest = _uniquePath(quarantineDir, p.basename(filePath));
    final size = await File(filePath).length();
    await File(filePath).rename(dest);

    final db = await _db.database;
    await db.insert('file_operations', {
      'batch_id': _uuid.v4(),
      'operation_type': 'quarantine',
      'source_path': filePath,
      'destination_path': dest,
      'size_bytes': size,
      'status': 'completed',
      'undone': 0,
      'created_at': DateTime.now().toIso8601String(),
    });
    return dest;
  }

  Future<List<Map<String, Object?>>> getRecentBatches() async {
    final db = await _db.database;
    return db.rawQuery('''
      SELECT batch_id, operation_type, COUNT(*) as file_count,
             MIN(created_at) as created_at, MAX(undone) as undone
      FROM file_operations
      GROUP BY batch_id
      ORDER BY created_at DESC
      LIMIT 30
    ''');
  }

  String _uniquePath(String dir, String fileName) {
    var candidate = p.join(dir, fileName);
    if (!File(candidate).existsSync()) return candidate;
    final stem = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var counter = 1;
    while (File(candidate).existsSync()) {
      candidate = p.join(dir, '${stem}_$counter$ext');
      counter++;
    }
    return candidate;
  }
}
