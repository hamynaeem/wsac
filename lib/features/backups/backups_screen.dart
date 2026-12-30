import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class BackupsScreen extends ConsumerStatefulWidget {
  const BackupsScreen({super.key});

  @override
  ConsumerState<BackupsScreen> createState() => _BackupsScreenState();
}

class _BackupsScreenState extends ConsumerState<BackupsScreen> {
  bool _running = false;
  String _status = '';
  String _backupType = 'full';

  Future<void> _backupProject(ProjectRecord project) async {
    setState(() {
      _running = true;
      _status = 'Backing up ${project.name}...';
    });
    try {
      final res = await ref.read(backupServiceProvider).createBackup(
            projectId: project.id,
            projectName: project.name,
            sourcePath: project.path,
            backupType: _backupType,
            onProgress: (m) {
              if (mounted) setState(() => _status = m);
            },
          );
      ref.invalidate(backupsListProvider);
      ref.invalidate(dashboardStatsProvider);
      ref.invalidate(logsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Verified backup complete: ${res.fileCount} files (${formatBytes(res.sizeBytes)})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Backup failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _previewAndRestore(BackupRecord backup) async {
    try {
      final preview = await ref.read(backupServiceProvider).previewRestore(backup);
      final targetCtrl = TextEditingController(
        text: '${backup.sourcePath}_restored',
      );
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Restore Preview — ${backup.projectName}'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${preview.totalEntries} files in verified archive.'),
                const SizedBox(height: 8),
                TextField(
                  controller: targetCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Restore Target Folder (source is never overwritten)',
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 160,
                  child: ListView(
                    children: preview.entries
                        .map((e) => Text(e, style: const TextStyle(fontSize: 11, fontFamily: 'Consolas')))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore Now')),
          ],
        ),
      );
      if (ok == true) {
        final count = await ref.read(backupServiceProvider).restoreBackup(
              backup: backup,
              targetDirectory: targetCtrl.text.trim(),
            );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Restored $count file(s) safely.')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Restore error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsListProvider);
    final backupsAsync = ref.watch(backupsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Backup Mode:', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 10),
              DropdownButton<String>(
                value: _backupType,
                items: const [
                  DropdownMenuItem(value: 'full', child: Text('Full Archive')),
                  DropdownMenuItem(value: 'incremental', child: Text('Incremental')),
                ],
                onChanged: (v) => setState(() => _backupType = v ?? 'full'),
              ),
              const SizedBox(width: 16),
              const Text(
                'Destination: D:\\AutomationBackups  ·  Sensitive files (.env, keys, tokens) excluded by default',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const Spacer(),
              if (_running)
                OutlinedButton.icon(
                  onPressed: () => ref.read(backupServiceProvider).requestCancel(),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: const Text('Cancel'),
                ),
            ],
          ),
          if (_running) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
            Text(_status, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text('Projects', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: projectsAsync.when(
                            loading: () => const Center(child: CircularProgressIndicator()),
                            error: (e, _) => Center(child: Text('$e')),
                            data: (list) {
                              if (list.isEmpty) {
                                return const Center(
                                  child: Text('Scan projects first to create backups.',
                                      style: TextStyle(color: Colors.grey)),
                                );
                              }
                              return ListView.separated(
                                itemCount: list.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final proj = list[i];
                                  return ListTile(
                                    title: Text(proj.name),
                                    subtitle: Text(proj.technology, style: const TextStyle(fontSize: 12)),
                                    trailing: FilledButton.icon(
                                      onPressed: _running ? null : () => _backupProject(proj),
                                      icon: const Icon(Icons.backup, size: 16),
                                      label: const Text('Backup'),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text('Backup History', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: backupsAsync.when(
                            loading: () => const Center(child: CircularProgressIndicator()),
                            error: (e, _) => Center(child: Text('$e')),
                            data: (history) {
                              if (history.isEmpty) {
                                return const Center(
                                  child: Text('No backups created yet.',
                                      style: TextStyle(color: Colors.grey)),
                                );
                              }
                              return ListView.separated(
                                itemCount: history.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final b = history[i];
                                  return ListTile(
                                    leading: Icon(
                                      b.verified ? Icons.verified : Icons.error_outline,
                                      color: b.verified ? AppTheme.successGreen : AppTheme.dangerRed,
                                    ),
                                    title: Text('${b.projectName} (${b.backupType})'),
                                    subtitle: Text(
                                      '${b.status} · ${b.fileCount} files · ${formatBytes(b.sizeBytes)}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    trailing: b.verified
                                        ? OutlinedButton(
                                            onPressed: () => _previewAndRestore(b),
                                            child: const Text('Restore'),
                                          )
                                        : null,
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
