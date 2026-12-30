import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../core/database/database_service.dart';
import '../core/security/command_validator.dart';

class CommandExecutionResult {
  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
  final Duration duration;

  const CommandExecutionResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.timedOut = false,
    required this.duration,
  });

  bool get isSuccess => exitCode == 0 && !timedOut;
}

/// Controlled process execution engine with executable allowlisting,
/// safe working directory validation, timeout controls, secret redaction,
/// and clean Windows process-tree termination.
class ProcessService {
  final DatabaseService _db;

  ProcessService(this._db);

  Future<CommandExecutionResult> runAllowed({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    Duration timeout = const Duration(minutes: 5),
    String module = 'process',
    int? projectId,
    Map<String, String>? environment,
  }) async {
    final execCheck = CommandValidator.validateExecutable(executable);
    if (!execCheck.isValid) {
      await _db.log(module, 'error', 'Blocked command: ${execCheck.reason}',
          projectId: projectId);
      throw SecurityException(execCheck.reason!);
    }

    final argCheck = CommandValidator.validateArguments(arguments);
    if (!argCheck.isValid) {
      await _db.log(module, 'error', 'Blocked arguments: ${argCheck.reason}',
          projectId: projectId);
      throw SecurityException(argCheck.reason!);
    }

    final pathCheck = CommandValidator.validateSafePath(workingDirectory);
    if (!pathCheck.isValid) {
      await _db.log(module, 'error', 'Blocked path: ${pathCheck.reason}',
          projectId: projectId);
      throw SecurityException(pathCheck.reason!);
    }

    final started = DateTime.now();
    await _db.log(
      module,
      'info',
      'Executing: $executable ${arguments.join(' ')}',
      details: 'cwd=$workingDirectory',
      projectId: projectId,
    );

    final proc = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: Platform.isWindows &&
          (executable.endsWith('.bat') || executable.endsWith('.cmd')),
      environment: environment,
    );

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();

    final outSub = proc.stdout.transform(utf8.decoder).listen(stdoutBuf.write);
    final errSub = proc.stderr.transform(utf8.decoder).listen(stderrBuf.write);

    bool timedOut = false;
    int exitCode = -1;
    try {
      exitCode = await proc.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      await killProcessTree(proc.pid);
    } finally {
      await outSub.cancel();
      await errSub.cancel();
    }

    final duration = DateTime.now().difference(started);
    final cleanOut = CommandValidator.redactSecrets(stdoutBuf.toString());
    final cleanErr = CommandValidator.redactSecrets(stderrBuf.toString());

    await _db.log(
      module,
      exitCode == 0 && !timedOut ? 'info' : 'warn',
      timedOut
          ? 'Command timed out after ${timeout.inSeconds}s: $executable'
          : 'Command finished (exit=$exitCode, ${duration.inMilliseconds}ms): $executable',
      details: cleanErr.isNotEmpty ? cleanErr : null,
      projectId: projectId,
    );

    return CommandExecutionResult(
      exitCode: exitCode,
      stdout: cleanOut,
      stderr: cleanErr,
      timedOut: timedOut,
      duration: duration,
    );
  }

  /// Starts a long-running background process (e.g., dev server) after validation.
  Future<Process> startManaged({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    String module = 'backend',
    int? projectId,
  }) async {
    final execCheck = CommandValidator.validateExecutable(executable);
    if (!execCheck.isValid) throw SecurityException(execCheck.reason!);

    final argCheck = CommandValidator.validateArguments(arguments);
    if (!argCheck.isValid) throw SecurityException(argCheck.reason!);

    final pathCheck = CommandValidator.validateSafePath(workingDirectory);
    if (!pathCheck.isValid) throw SecurityException(pathCheck.reason!);

    await _db.log(
      module,
      'info',
      'Starting managed service: $executable ${arguments.join(' ')}',
      details: 'cwd=$workingDirectory',
      projectId: projectId,
    );

    return Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: Platform.isWindows &&
          (executable.endsWith('.bat') || executable.endsWith('.cmd')),
    );
  }

  /// Terminates a Windows process tree cleanly using `taskkill /F /T /PID`.
  Future<bool> killProcessTree(int pid) async {
    if (pid <= 0) return false;
    if (Platform.isWindows) {
      final res = await Process.run('taskkill', ['/F', '/T', '/PID', '$pid']);
      return res.exitCode == 0;
    }
    return Process.killPid(pid, ProcessSignal.sigterm);
  }

  /// Opens a folder in Windows Explorer.
  Future<void> openFolder(String folderPath) async {
    final check = CommandValidator.validateSafePath(folderPath);
    if (!check.isValid) throw SecurityException(check.reason!);
    await Process.start('explorer.exe', [folderPath]);
  }

  /// Opens a terminal at the specified project path.
  Future<void> openTerminal(String folderPath) async {
    final check = CommandValidator.validateSafePath(folderPath);
    if (!check.isValid) throw SecurityException(check.reason!);
    await Process.start(
      'cmd.exe',
      ['/c', 'start', 'cmd.exe', '/K', 'cd', '/d', folderPath],
      runInShell: false,
    );
  }

  /// Opens a project in VS Code if available.
  Future<void> openInVsCode(String folderPath) async {
    final check = CommandValidator.validateSafePath(folderPath);
    if (!check.isValid) throw SecurityException(check.reason!);
    await Process.start('code.cmd', [folderPath], runInShell: true);
  }
}

class SecurityException implements Exception {
  final String message;
  SecurityException(this.message);
  @override
  String toString() => 'SecurityException: $message';
}
