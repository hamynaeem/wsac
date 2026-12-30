import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';

class SchedulerScreen extends ConsumerStatefulWidget {
  const SchedulerScreen({super.key});

  @override
  ConsumerState<SchedulerScreen> createState() => _SchedulerScreenState();
}

class _SchedulerScreenState extends ConsumerState<SchedulerScreen> {
  List<Map<String, Object?>> _tasks = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await ref.read(schedulerServiceProvider).getTasks();
    if (mounted) {
      setState(() {
        _tasks = rows;
        _loading = false;
      });
    }
  }

  Future<void> _addTask() async {
    final nameCtrl = TextEditingController();
    String taskType = 'project_backup';
    String schedule = 'Daily 02:00';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('New Scheduled Task'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Task Name'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: taskType,
                items: const [
                  DropdownMenuItem(value: 'project_backup', child: Text('Daily Project Backup')),
                  DropdownMenuItem(value: 'db_backup', child: Text('Weekly Database Backup')),
                  DropdownMenuItem(value: 'health_check', child: Text('System Health Report')),
                  DropdownMenuItem(value: 'update_check', child: Text('Software Update Check')),
                ],
                onChanged: (v) => setLocal(() => taskType = v ?? taskType),
                decoration: const InputDecoration(labelText: 'Type'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: schedule,
                items: const [
                  DropdownMenuItem(value: 'Daily 02:00', child: Text('Daily 02:00')),
                  DropdownMenuItem(value: 'Weekly Sun 03:00', child: Text('Weekly Sun 03:00')),
                  DropdownMenuItem(value: 'Every 6 Hours', child: Text('Every 6 Hours')),
                ],
                onChanged: (v) => setLocal(() => schedule = v ?? schedule),
                decoration: const InputDecoration(labelText: 'Schedule'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await ref.read(schedulerServiceProvider).createTask(
            name: nameCtrl.text.trim(),
            taskType: taskType,
            schedule: schedule,
          );
      await _load();
      ref.invalidate(dashboardStatsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Automated schedules (destructive operations remain disabled unless separately approved).',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
              ),
              FilledButton.icon(
                onPressed: _addTask,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Task'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Card(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _tasks.isEmpty
                      ? const Center(
                          child: Text('No scheduled automation tasks configured yet.',
                              style: TextStyle(color: Colors.grey)),
                        )
                      : ListView.separated(
                          itemCount: _tasks.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final t = _tasks[i];
                            final id = t['id'] as int;
                            final enabled = (t['enabled'] as int? ?? 0) == 1;
                            return ListTile(
                              title: Text(t['name'] as String),
                              subtitle: Text('${t['task_type']} · ${t['schedule']} · Status: ${t['last_status']}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Switch(
                                    value: enabled,
                                    onChanged: (v) async {
                                      await ref.read(schedulerServiceProvider).setTaskEnabled(id, v);
                                      await _load();
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      await ref.read(schedulerServiceProvider).deleteTask(id);
                                      await _load();
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
