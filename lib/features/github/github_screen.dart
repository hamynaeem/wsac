import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../services/github_service.dart';

class GitHubScreen extends ConsumerStatefulWidget {
  const GitHubScreen({super.key});

  @override
  ConsumerState<GitHubScreen> createState() => _GitHubScreenState();
}

class _GitHubScreenState extends ConsumerState<GitHubScreen> {
  GitStatusInfo? _status;
  ProjectRecord? _selected;
  bool _hasToken = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _checkToken();
  }

  Future<void> _checkToken() async {
    final has = await ref.read(githubServiceProvider).hasToken();
    if (mounted) setState(() => _hasToken = has);
  }

  Future<void> _inspect(ProjectRecord proj) async {
    setState(() {
      _selected = proj;
      _loading = true;
    });
    final info = await ref.read(githubServiceProvider).inspectRepository(proj.path);
    if (mounted) {
      setState(() {
        _status = info;
        _loading = false;
      });
    }
  }

  Future<void> _configureToken() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Store GitHub Token (DPAPI)'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'GitHub Personal Access Token',
            hintText: 'ghp_...',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save Securely')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await ref.read(githubServiceProvider).saveToken(ctrl.text.trim());
      await _checkToken();
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(_hasToken ? Icons.lock : Icons.lock_open,
                      color: _hasToken ? Colors.green : Colors.amber),
                  const SizedBox(width: 10),
                  Text(_hasToken
                      ? 'GitHub token stored securely in Windows DPAPI.'
                      : 'No GitHub token configured (read-only Git CLI still works).'),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _configureToken,
                    icon: const Icon(Icons.key, size: 16),
                    label: Text(_hasToken ? 'Update Token' : 'Set Token'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Card(
                    child: projectsAsync.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (e, _) => Center(child: Text('$e')),
                      data: (list) {
                        final repos = list.where((p) => p.hasGit).toList();
                        if (repos.isEmpty) {
                          return const Center(
                            child: Text('No Git repositories discovered yet.',
                                style: TextStyle(color: Colors.grey)),
                          );
                        }
                        return ListView.separated(
                          itemCount: repos.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final r = repos[i];
                            return ListTile(
                              selected: _selected?.id == r.id,
                              title: Text(r.name),
                              subtitle: Text('Branch: ${r.gitBranch ?? "unknown"}'),
                              onTap: () => _inspect(r),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 2,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : _status == null
                              ? const Center(
                                  child: Text('Select a Git repository to inspect.',
                                      style: TextStyle(color: Colors.grey)),
                                )
                              : ListView(
                                  children: [
                                    Text(_selected?.name ?? '',
                                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 6),
                                    Text('Branch: ${_status!.branch ?? "—"}'),
                                    Text('Remote: ${_status!.remoteUrl ?? "—"}'),
                                    const Divider(height: 24),
                                    Text(
                                      'Uncommitted Changes (${_status!.uncommittedChanges.length})',
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 6),
                                    if (_status!.uncommittedChanges.isEmpty)
                                      const Text('Working tree clean.', style: TextStyle(color: Colors.grey))
                                    else
                                      ..._status!.uncommittedChanges.map((c) => Text(c,
                                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 12))),
                                    const Divider(height: 24),
                                    const Text('Recent Commits',
                                        style: TextStyle(fontWeight: FontWeight.w600)),
                                    const SizedBox(height: 6),
                                    ..._status!.recentCommits.map((c) => Text(c,
                                        style: const TextStyle(fontFamily: 'Consolas', fontSize: 12))),
                                  ],
                                ),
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
