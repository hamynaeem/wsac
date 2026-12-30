import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../core/database/database_service.dart';
import '../core/models/models.dart';
import '../core/security/command_validator.dart';
import 'process_service.dart';

class RunningServiceInfo {
  final int commandId;
  final int projectId;
  final String label;
  final int pid;
  final int? port;
  final DateTime startedAt;
  final List<String> outputLines;

  RunningServiceInfo({
    required this.commandId,
    required this.projectId,
    required this.label,
    required this.pid,
    this.port,
    required this.startedAt,
    List<String>? outputLines,
  }) : outputLines = outputLines ?? [];
}

/// Manages approval-gated commands, live backend processes, PID tracking,
/// port conflict detection, and streaming stdout/stderr buffers.
class BackendService {
  final DatabaseService _db;
  final ProcessService _process;

  final Map<int, RunningServiceInfo> _running = {};
  final StreamController<void> _updates = StreamController<void>.broadcast();

  BackendService(this._db, this._process);

  Stream<void> get onStateChange => _updates.stream;

  Map<int, RunningServiceInfo> get runningServices => Map.unmodifiable(_running);

  Future<List<ProjectCommand>> getCommandsForProject(int projectId) async {
    final db = await _db.database;
    final rows = await db.query(
      'project_commands',
      where: 'project_id = ?',
      whereArgs: [projectId],
      orderBy: 'approved DESC, category ASC, label ASC',
    );
    return rows.map(ProjectCommand.fromMap).toList();
  }

  Future<List<ProjectCommand>> getAllCommands() async {
    final db = await _db.database;
    final rows = await db.query(
      'project_commands',
      orderBy: 'approved DESC, project_id ASC, label ASC',
    );
    return rows.map(ProjectCommand.fromMap).toList();
  }

  Future<void> setCommandApproved(int commandId, bool approved) async {
    final db = await _db.database;
    await db.update(
      'project_commands',
      {'approved': approved ? 1 : 0},
      where: 'id = ?',
      whereArgs: [commandId],
    );
    await _db.log(
      'backend',
      'info',
      'Command #$commandId ${approved ? "approved" : "revoked"} by user.',
    );
    _updates.add(null);
  }

  Future<void> updateCommand({
    required int commandId,
    required String label,
    required String command,
    required String workingDir,
  }) async {
    final (exec, args) = CommandValidator.parseCommandLine(command);
    final execCheck = CommandValidator.validateExecutable(exec);
    if (!execCheck.isValid) throw SecurityException(execCheck.reason!);
    final argCheck = CommandValidator.validateArguments(args);
    if (!argCheck.isValid) throw SecurityException(argCheck.reason!);
    final pathCheck = CommandValidator.validateSafePath(workingDir);
    if (!pathCheck.isValid) throw SecurityException(pathCheck.reason!);

    final db = await _db.database;
    await db.update(
      'project_commands',
      {
        'label': label,
        'command': command,
        'working_dir': workingDir,
        'approved': 0, // Require re-approval after edit.
      },
      where: 'id = ?',
      whereArgs: [commandId],
    );
    _updates.add(null);
  }

  Future<void> addCustomCommand({
    required int projectId,
    required String label,
    required String command,
    required String workingDir,
    String category = 'backend',
    bool approved = false,
  }) async {
    final (exec, args) = CommandValidator.parseCommandLine(command);
    final execCheck = CommandValidator.validateExecutable(exec);
    if (!execCheck.isValid) throw SecurityException(execCheck.reason!);
    final argCheck = CommandValidator.validateArguments(args);
    if (!argCheck.isValid) throw SecurityException(argCheck.reason!);
    final pathCheck = CommandValidator.validateSafePath(workingDir);
    if (!pathCheck.isValid) throw SecurityException(pathCheck.reason!);

    final db = await _db.database;
    await db.insert('project_commands', {
      'project_id': projectId,
      'label': label,
      'command': command,
      'working_dir': workingDir,
      'category': category,
      'approved': approved ? 1 : 0,
      'source': 'manual',
      'created_at': DateTime.now().toIso8601String(),
    });
    _updates.add(null);
  }

  /// Checks if a TCP port is already in use on localhost.
  Future<bool> isPortInUse(int port) async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      await server.close();
      return false;
    } catch (_) {
      return true;
    }
  }

  /// Finds the PID listening on a given port via PowerShell/netstat.
  Future<int?> findPidUsingPort(int port) async {
    if (!Platform.isWindows) return null;
    try {
      final res = await Process.run('netstat', ['-ano']);
      if (res.exitCode != 0) return null;
      final lines = (res.stdout as String).split('\n');
      final portToken = ':$port';
      for (final line in lines) {
        if (line.contains(portToken) && line.contains('LISTENING')) {
          final parts = line.trim().split(RegExp(r'\s+'));
          if (parts.isNotEmpty) {
            return int.tryParse(parts.last);
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Starts an approved command as a tracked backend service.
  Future<RunningServiceInfo> startCommand(
    ProjectCommand cmd, {
    int? port,
  }) async {
    if (!cmd.approved) {
      throw SecurityException(
        'Command "${cmd.label}" must be explicitly approved before execution.',
      );
    }
    if (cmd.id == null) {
      throw ArgumentError('Command must be saved in SQLite before running.');
    }
    if (_running.containsKey(cmd.id)) {
      return _running[cmd.id]!;
    }
    if (port != null && await isPortInUse(port)) {
      final conflictPid = await findPidUsingPort(port);
      throw StateError(
        'Port $port is already in use${conflictPid != null ? " (PID $conflictPid)" : ""}.',
      );
    }

    final (exec, args) = CommandValidator.parseCommandLine(cmd.command);
    final proc = await _process.startManaged(
      executable: exec,
      arguments: args,
      workingDirectory: cmd.workingDir,
      module: 'backend',
      projectId: cmd.projectId,
    );

    final info = RunningServiceInfo(
      commandId: cmd.id!,
      projectId: cmd.projectId,
      label: cmd.label,
      pid: proc.pid,
      port: port,
      startedAt: DateTime.now(),
    );
    _running[cmd.id!] = info;

    final db = await _db.database;
    await db.update(
      'projects',
      {'backend_status': 'running'},
      where: 'id = ?',
      whereArgs: [cmd.projectId],
    );
    final svcId = await db.insert('project_services', {
      'project_id': cmd.projectId,
      'command_id': cmd.id,
      'name': cmd.label,
      'pid': proc.pid,
      'port': port,
      'status': 'running',
      'started_at': info.startedAt.toIso8601String(),
    });

    void appendLines(String chunk, {bool isErr = false}) {
      for (final line in chunk.split('\n')) {
        if (line.trim().isEmpty) continue;
        final safe = CommandValidator.redactSecrets(line.trimRight());
        info.outputLines.add(isErr ? '[ERR] $safe' : safe);
        if (info.outputLines.length > 500) {
          info.outputLines.removeAt(0);
        }
      }
      _updates.add(null);
    }

    proc.stdout.transform(utf8.decoder).listen((s) => appendLines(s));
    proc.stderr.transform(utf8.decoder).listen((s) => appendLines(s, isErr: true));

    proc.exitCode.then((code) async {
      _running.remove(cmd.id);
      info.outputLines.add('[WSAC] Process exited with code $code');
      await db.update(
        'project_services',
        {
          'status': code == 0 ? 'stopped' : 'error',
          'stopped_at': DateTime.now().toIso8601String(),
          if (code != 0) 'last_error': 'Exit code $code',
        },
        where: 'id = ?',
        whereArgs: [svcId],
      );
      await db.update(
        'projects',
        {'backend_status': 'stopped'},
        where: 'id = ?',
        whereArgs: [cmd.projectId],
      );
      _updates.add(null);
    });

    _updates.add(null);
    return info;
  }

  Future<void> stopCommand(int commandId) async {
    final info = _running[commandId];
    if (info == null) return;
    await _process.killProcessTree(info.pid);
    _running.remove(commandId);
    final db = await _db.database;
    await db.update(
      'projects',
      {'backend_status': 'stopped'},
      where: 'id = ?',
      whereArgs: [info.projectId],
    );
    await _db.log(
      'backend',
      'info',
      'Stopped service "${info.label}" (PID ${info.pid}).',
      projectId: info.projectId,
    );
    _updates.add(null);
  }

  Future<void> restartCommand(ProjectCommand cmd, {int? port}) async {
    if (cmd.id != null && _running.containsKey(cmd.id)) {
      await stopCommand(cmd.id!);
      await Future.delayed(const Duration(milliseconds: 600));
    }
    await startCommand(cmd, port: port);
  }

  void dispose() {
    _updates.close();
  }
}
