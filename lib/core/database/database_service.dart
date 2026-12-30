import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../constants/app_constants.dart';
import '../security/command_validator.dart';
import 'migrations.dart';

/// Singleton SQLite database manager using sqflite_common_ffi on Windows.
class DatabaseService {
  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final appSupport = await getApplicationSupportDirectory();
    final dbDir = Directory(p.join(appSupport.path, 'db'));
    if (!await dbDir.exists()) {
      await dbDir.create(recursive: true);
    }
    final dbPath = p.join(dbDir.path, 'wsac.db');
    return openDatabaseWithPath(dbPath);
  }

  /// Opens a database at an explicit path (useful for unit tests).
  Future<Database> openDatabaseWithPath(String dbPath) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: DatabaseMigrations.currentVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (db, version) async {
          await DatabaseMigrations.run(db, 0, version);
          await _seedDefaults(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await DatabaseMigrations.run(db, oldVersion, newVersion);
        },
      ),
    );
    _db = db;
    return db;
  }

  /// Creates a safety copy of the SQLite database before schema upgrades.
  Future<String?> backupDatabaseFile(String dbPath) async {
    final file = File(dbPath);
    if (!await file.exists()) return null;
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final backupPath = '$dbPath.$stamp.bak';
    await file.copy(backupPath);
    return backupPath;
  }

  /// Runs SQLite PRAGMA integrity_check and returns true if healthy.
  Future<bool> verifyIntegrity() async {
    final db = await database;
    final rows = await db.rawQuery('PRAGMA integrity_check;');
    if (rows.isEmpty) return false;
    final val = rows.first.values.first?.toString().toLowerCase();
    return val == 'ok';
  }

  Future<void> _seedDefaults(Database db) async {
    final now = DateTime.now().toIso8601String();
    final defaults = {
      'theme_mode': 'dark',
      'backup_destination': AppConstants.defaultBackupDestination,
      'scan_roots': AppConstants.defaultScanRoots.join('\n'),
      'max_scan_depth': AppConstants.defaultMaxScanDepth.toString(),
      'monitor_interval_seconds':
          AppConstants.defaultMonitorIntervalSeconds.toString(),
      'alert_cpu_percent': '85',
      'alert_ram_percent': '85',
      'alert_disk_free_gb': '15',
      'ai_enabled': 'true',
      'ai_provider': 'local',
      'ai_base_url': '',
      'ai_model': '',
      'first_run_completed': 'false',
    };
    for (final entry in defaults.entries) {
      await db.insert(
        'app_settings',
        {'key': entry.key, 'value': entry.value, 'updated_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> log(
    String module,
    String level,
    String message, {
    String? details,
    int? projectId,
  }) async {
    final db = await database;
    await db.insert('automation_logs', {
      'module': module,
      'level': level,
      'message': CommandValidator.redactSecrets(message),
      'details': details != null ? CommandValidator.redactSecrets(details) : null,
      'project_id': projectId,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }
}
