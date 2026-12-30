import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class BackendLauncherScreen extends ConsumerStatefulWidget {
  const BackendLauncherScreen({super.key});

  @override
  ConsumerState<BackendLauncherScreen> createState() =>
      _BackendLauncherScreenState();
}

class _BackendLauncherScreenState extends ConsumerState<BackendLauncherScreen> {
  List<ProjectCommand> _commands = [];
  int? _selectedCommandId;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    ref.read(backendServiceProvider).onStateChange.listen((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final cmds = await ref.read(backendServiceProvider).getAllCommands();
    if (mounted) {
      setState(() {
        _commands = cmds;
        _loading = false;
      });
    }
  }

  Future<void> _approveAndToggle(ProjectCommand cmd) async {
    final svc = ref.read(backendServiceProvider);
    if (!cmd.approved) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Approve Command?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Label: ${cmd.label}'),
              const SizedBox(height: 6),
              SelectableText('Command: ${cmd.command}',
                  style: const TextStyle(fontFamily: 'Consolas', fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text('Working Dir: ${cmd.workingDir}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Approve')),
          ],
        ),
      );
      if (confirm == true) {
        await svc.setCommandApproved(cmd.id!, true);
      }
    } else {
      await svc.setCommandApproved(cmd.id!, false);
    }
  }

  Future<void> _start(ProjectCommand cmd) async {
    try {
      await ref.read(backendServiceProvider).startCommand(cmd);
      setState(() => _selectedCommandId = cmd.id);
      ref.invalidate(dashboardStatsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Start failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(backendServiceProvider);
    final running = backend.runningServices;
    final selectedOutput = _selectedCommandId != null
        ? running[_selectedCommandId]?.outputLines ?? const <String>[]
        : const <String>[];

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Card(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _commands.isEmpty
                      ? const Center(
                          child: Text(
                            'No commands detected yet. Scan projects first to detect commands.',
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _commands.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final cmd = _commands[i];
                            final info = cmd.id != null ? running[cmd.id] : null;
                            final isRunning = info != null;
                            return ListTile(
                              selected: cmd.id == _selectedCommandId,
                              onTap: () => setState(() => _selectedCommandId = cmd.id),
                              leading: Icon(
                                isRunning
                                    ? Icons.play_circle_fill
                                    : cmd.approved
                                        ? Icons.verified_outlined
                                        : Icons.pending_outlined,
                                color: isRunning
                                    ? AppTheme.successGreen
                                    : cmd.approved
                                        ? AppTheme.accentTeal
                                        : Colors.grey,
                              ),
                              title: Text(
                                '${cmd.label} (${cmd.category})',
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                              subtitle: Text(
                                '${cmd.command}\n${cmd.workingDir}${isRunning ? " · PID ${info.pid}" : ""}',
                                style: const TextStyle(fontSize: 11, fontFamily: 'Consolas'),
                              ),
                              isThreeLine: true,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () => _approveAndToggle(cmd),
                                    child: Text(cmd.approved ? 'Approved' : 'Approve'),
                                  ),
                                  if (cmd.approved && !isRunning)
                                    FilledButton.icon(
                                      onPressed: () => _start(cmd),
                                      icon: const Icon(Icons.play_arrow, size: 16),
                                      label: const Text('Start'),
                                    ),
                                  if (isRunning)
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: AppTheme.dangerRed,
                                      ),
                                      onPressed: () => backend.stopCommand(cmd.id!),
                                      icon: const Icon(Icons.stop, size: 16),
                                      label: const Text('Stop'),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 2,
            child: Card(
              color: const Color(0xFF0D1017),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Live Process Output',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const Divider(color: Color(0xFF232836)),
                    Expanded(
                      child: selectedOutput.isEmpty
                          ? const Center(
                              child: Text(
                                'Select a running service to stream output.',
                                style: TextStyle(color: Colors.grey, fontSize: 12),
                              ),
                            )
                          : ListView.builder(
                              itemCount: selectedOutput.length,
                              itemBuilder: (_, i) => SelectableText(
                                selectedOutput[i],
                                style: TextStyle(
                                  fontFamily: 'Consolas',
                                  fontSize: 11,
                                  color: selectedOutput[i].startsWith('[ERR]')
                                      ? Colors.redAccent
                                      : Colors.greenAccent,
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
