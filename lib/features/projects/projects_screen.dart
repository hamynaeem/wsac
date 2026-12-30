import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key});

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  bool _scanning = false;
  String _statusText = '';
  String _search = '';
  String _techFilter = 'All';

  Future<void> _runScan() async {
    setState(() {
      _scanning = true;
      _statusText = 'Starting scan...';
    });
    try {
      final count = await ref.read(discoveryServiceProvider).scanAll(
        onProgress: (msg) {
          if (mounted) setState(() => _statusText = msg);
        },
      );
      ref.invalidate(projectsListProvider);
      ref.invalidate(dashboardStatsProvider);
      ref.invalidate(logsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Discovery complete: $count project(s) indexed.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scan failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _showAddRootDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Scan Root'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Directory Path',
            hintText: r'E:\MyProjects',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      final svc = ref.read(discoveryServiceProvider);
      final roots = await svc.getScanRoots();
      if (!roots.contains(ctrl.text.trim())) {
        roots.add(ctrl.text.trim());
        await svc.setScanRoots(roots);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Added scan root: ${ctrl.text.trim()}')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search projects or paths...',
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                  onChanged: (v) => setState(() => _search = v.toLowerCase()),
                ),
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _techFilter,
                items: const ['All', 'Flutter', 'Angular', 'Laravel', 'Node.js', 'FastAPI', 'Python']
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setState(() => _techFilter = v ?? 'All'),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _showAddRootDialog,
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('Add Root'),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _scanning ? null : _runScan,
                icon: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.radar, size: 18),
                label: Text(_scanning ? 'Scanning...' : 'Scan Projects'),
              ),
            ],
          ),
          if (_scanning) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(),
            const SizedBox(height: 4),
            Text(_statusText, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: projectsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (projects) {
                final filtered = projects.where((p) {
                  if (_techFilter != 'All' && p.technology != _techFilter) return false;
                  if (_search.isNotEmpty &&
                      !p.name.toLowerCase().contains(_search) &&
                      !p.path.toLowerCase().contains(_search)) {
                    return false;
                  }
                  return true;
                }).toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.folder_off_outlined, size: 48, color: Colors.grey),
                        const SizedBox(height: 12),
                        const Text(
                          'No projects discovered yet.',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Click "Scan Projects" to inspect your configured development roots (E:\\Flutter, E:\\Angular).',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  );
                }

                return Card(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => _ProjectRow(project: filtered[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectRow extends ConsumerWidget {
  final ProjectRecord project;
  const _ProjectRow({required this.project});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proc = ref.read(processServiceProvider);
    final isNested = project.parentPath != null;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: CircleAvatar(
        radius: 18,
        child: Text(
          project.technology.substring(0, 1).toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      title: Row(
        children: [
          Text(project.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Chip(
            label: Text(project.technology, style: const TextStyle(fontSize: 11)),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
          if (isNested) ...[
            const SizedBox(width: 6),
            const Chip(
              label: Text('Sub-project', style: TextStyle(fontSize: 10)),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
            ),
          ],
          if (project.hasGit) ...[
            const SizedBox(width: 6),
            Chip(
              label: Text(project.gitBranch ?? 'git', style: const TextStyle(fontSize: 10)),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.commit, size: 12),
            ),
          ],
        ],
      ),
      subtitle: Text(
        '${project.path}  ·  Confidence ${(project.confidence * 100).round()}%  ·  Evidence: ${project.evidence.join(", ")}',
        style: const TextStyle(fontSize: 12, color: Colors.grey),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Open Folder',
            icon: const Icon(Icons.folder_open, size: 19),
            onPressed: () => proc.openFolder(project.path),
          ),
          IconButton(
            tooltip: 'Open Terminal',
            icon: const Icon(Icons.terminal, size: 19),
            onPressed: () => proc.openTerminal(project.path),
          ),
          IconButton(
            tooltip: 'Open in VS Code',
            icon: const Icon(Icons.code, size: 19),
            onPressed: () => proc.openInVsCode(project.path),
          ),
        ],
      ),
    );
  }
}
