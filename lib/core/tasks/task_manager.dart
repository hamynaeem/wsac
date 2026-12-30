import 'dart:async';
import 'package:uuid/uuid.dart';
import '../errors/app_error.dart';

enum ManagedTaskStatus { pending, running, completed, failed, cancelled }

class ManagedTask {
  final String id;
  final String key;
  final String name;
  final String module;
  ManagedTaskStatus status;
  final DateTime startedAt;
  DateTime? endedAt;
  double? progress;
  String? errorMessage;

  ManagedTask({
    required this.id,
    required this.key,
    required this.name,
    required this.module,
    this.status = ManagedTaskStatus.pending,
    required this.startedAt,
    this.endedAt,
    this.progress,
    this.errorMessage,
  });
}

/// Centralized task execution engine preventing duplicate concurrent execution
/// of conflicting jobs (e.g., two simultaneous backups or index scans on the same key).
class TaskManager {
  static const _uuid = Uuid();
  final List<ManagedTask> _tasks = [];
  final Set<String> _activeKeys = {};
  final StreamController<List<ManagedTask>> _stream =
      StreamController<List<ManagedTask>>.broadcast();

  Stream<List<ManagedTask>> get tasksStream => _stream.stream;
  List<ManagedTask> get tasks => List.unmodifiable(_tasks);

  bool isKeyRunning(String key) => _activeKeys.contains(key);

  Future<T> runExclusive<T>({
    required String key,
    required String name,
    required String module,
    required Future<T> Function(void Function(double progress) report) action,
  }) async {
    if (_activeKeys.contains(key)) {
      throw AppError(
        module: module,
        operation: name,
        category: ErrorCategory.validation,
        userMessage: '"$name" is already running. Wait for it to finish before starting again.',
      );
    }

    final task = ManagedTask(
      id: _uuid.v4(),
      key: key,
      name: name,
      module: module,
      status: ManagedTaskStatus.running,
      startedAt: DateTime.now(),
      progress: 0.0,
    );
    _activeKeys.add(key);
    _tasks.insert(0, task);
    if (_tasks.length > 100) _tasks.removeLast();
    _emit();

    try {
      final result = await action((p) {
        task.progress = p.clamp(0.0, 1.0);
        _emit();
      });
      task.status = ManagedTaskStatus.completed;
      task.progress = 1.0;
      task.endedAt = DateTime.now();
      _emit();
      return result;
    } catch (e) {
      final isCancel = e.toString().toLowerCase().contains('cancel');
      task.status = isCancel ? ManagedTaskStatus.cancelled : ManagedTaskStatus.failed;
      task.errorMessage = e.toString();
      task.endedAt = DateTime.now();
      _emit();
      rethrow;
    } finally {
      _activeKeys.remove(key);
      _emit();
    }
  }

  void _emit() {
    if (!_stream.isClosed) _stream.add(List.unmodifiable(_tasks));
  }

  void dispose() => _stream.close();
}
