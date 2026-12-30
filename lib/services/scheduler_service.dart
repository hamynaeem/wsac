import '../core/database/database_service.dart';

/// Automation scheduler storing persistent jobs in SQLite and optionally
/// integrating with Windows Task Scheduler (`schtasks`).
/// Destructive scheduled actions remain disabled by default.
class SchedulerService {
  final DatabaseService _db;

  SchedulerService(this._db);

  Future<List<Map<String, Object?>>> getTasks() async {
    final db = await _db.database;
    return db.query('automation_tasks', orderBy: 'id DESC');
  }

  Future<int> createTask({
    required String name,
    required String taskType,
    required String schedule,
    int? targetId,
  }) async {
    final db = await _db.database;
    final id = await db.insert('automation_tasks', {
      'name': name,
      'task_type': taskType,
      'schedule': schedule,
      'target_id': targetId,
      'windows_task_name': 'WSAC_${name.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')}',
      'enabled': 1,
      'last_status': 'idle',
      'created_at': DateTime.now().toIso8601String(),
    });
    await _db.log('scheduler', 'info', 'Created scheduled task "$name" ($schedule).');
    return id;
  }

  Future<void> setTaskEnabled(int id, bool enabled) async {
    final db = await _db.database;
    await db.update(
      'automation_tasks',
      {'enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteTask(int id) async {
    final db = await _db.database;
    await db.delete('automation_tasks', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> recordExecution(int id, String status, {String? error}) async {
    final db = await _db.database;
    await db.update(
      'automation_tasks',
      {
        'last_run_at': DateTime.now().toIso8601String(),
        'last_status': status,
        'last_error': error,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
