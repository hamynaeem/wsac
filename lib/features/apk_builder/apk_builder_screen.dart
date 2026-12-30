import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/apk_build_service.dart';

class ApkBuilderScreen extends ConsumerStatefulWidget {
  const ApkBuilderScreen({super.key});

  @override
  ConsumerState<ApkBuilderScreen> createState() => _ApkBuilderScreenState();
}

class _ApkBuilderScreenState extends ConsumerState<ApkBuilderScreen> {
  AndroidEnvironmentCheck? _env;
  bool _building = false;
  String _selectedLog = '';

  @override
  void initState() {
    super.initState();
    _checkEnv();
  }

  Future<void> _checkEnv() async {
    final env = await ref.read(apkBuildServiceProvider).checkEnvironment();
    if (mounted) setState(() => _env = env);
  }

  Future<void> _run(ProjectRecord project, String buildType) async {
    if (buildType.startsWith('release')) {
      final signing =
          await ref.read(apkBuildServiceProvider).inspectSigning(project.path);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Confirm $buildType — ${project.name}'),
          content: Text(signing.summary),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start Build')),
          ],
        ),
      );
      if (ok != true) return;
    }

    setState(() {
      _building = true;
      _selectedLog = 'Running flutter $buildType for ${project.name}...';
    });
    try {
      final res = await ref.read(apkBuildServiceProvider).runBuild(
            project: project,
            buildType: buildType,
          );
      setState(() => _selectedLog = res.outputLog ?? 'Completed (${res.status}).');
      ref.invalidate(buildsListProvider);
      ref.invalidate(dashboardStatsProvider);
      ref.invalidate(logsProvider);
    } catch (e) {
      setState(() => _selectedLog = 'Build error: $e');
    } finally {
      if (mounted) setState(() => _building = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsListProvider);
    final buildsAsync = ref.watch(buildsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  _EnvChip('Flutter', _env?.flutterAvailable ?? false),
                  const SizedBox(width: 10),
                  _EnvChip('Android SDK', _env?.androidSdkAvailable ?? false),
                  const SizedBox(width: 10),
                  _EnvChip('Java / JDK', _env?.javaAvailable ?? false),
                  const SizedBox(width: 10),
                  _EnvChip('ANDROID_HOME', _env?.envVarsConfigured ?? false),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _checkEnv,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Re-check SDKs'),
                  ),
                ],
              ),
            ),
          ),
          if (_building) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    children: [
                      Expanded(
                        child: Card(
                          child: projectsAsync.when(
                            loading: () => const Center(child: CircularProgressIndicator()),
                            error: (e, _) => Center(child: Text('$e')),
                            data: (list) {
                              final flutterProjects = list
                                  .where((p) => p.technology == 'Flutter')
                                  .toList();
                              if (flutterProjects.isEmpty) {
                                return const Center(
                                  child: Text(
                                    'No Flutter projects discovered yet.',
                                    style: TextStyle(color: Colors.grey),
                                  ),
                                );
                              }
                              return ListView.separated(
                                itemCount: flutterProjects.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final proj = flutterProjects[i];
                                  return ListTile(
                                    title: Text(proj.name,
                                        style: const TextStyle(fontWeight: FontWeight.w600)),
                                    subtitle: Text(
                                      'v${proj.frameworkVersion ?? "unknown"} · ${proj.path}',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: Wrap(
                                      spacing: 6,
                                      children: [
                                        OutlinedButton(
                                          onPressed: _building ? null : () => _run(proj, 'analyze'),
                                          child: const Text('Analyze'),
                                        ),
                                        OutlinedButton(
                                          onPressed: _building ? null : () => _run(proj, 'debug_apk'),
                                          child: const Text('Debug APK'),
                                        ),
                                        FilledButton(
                                          onPressed: _building ? null : () => _run(proj, 'release_apk'),
                                          child: const Text('Release APK'),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text('Build History', style: TextStyle(fontWeight: FontWeight.w600)),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child: buildsAsync.when(
                                  loading: () => const Center(child: CircularProgressIndicator()),
                                  error: (e, _) => Center(child: Text('$e')),
                                  data: (builds) {
                                    if (builds.isEmpty) {
                                      return const Center(
                                        child: Text('No builds yet.', style: TextStyle(color: Colors.grey)),
                                      );
                                    }
                                    return ListView.separated(
                                      itemCount: builds.length,
                                      separatorBuilder: (_, _) => const Divider(height: 1),
                                      itemBuilder: (_, i) {
                                        final b = builds[i];
                                        return ListTile(
                                          dense: true,
                                          leading: Icon(
                                            b.status == 'completed'
                                                ? Icons.check_circle
                                                : Icons.error,
                                            color: b.status == 'completed'
                                                ? AppTheme.successGreen
                                                : AppTheme.dangerRed,
                                            size: 18,
                                          ),
                                          title: Text('${b.projectName} · ${b.buildType}'),
                                          subtitle: Text(
                                            '${b.status}${b.artifactSizeBytes != null ? " · ${formatBytes(b.artifactSizeBytes!)}" : ""}',
                                            style: const TextStyle(fontSize: 11),
                                          ),
                                          onTap: () => setState(
                                              () => _selectedLog = b.outputLog ?? ''),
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
                          const Text('Build Output',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          const Divider(color: Color(0xFF232836)),
                          Expanded(
                            child: SingleChildScrollView(
                              child: SelectableText(
                                _selectedLog.isEmpty
                                    ? 'Select a project action or build history entry to inspect logs.'
                                    : _selectedLog,
                                style: const TextStyle(
                                  fontFamily: 'Consolas',
                                  fontSize: 11,
                                  color: Colors.white70,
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
          ),
        ],
      ),
    );
  }
}

class _EnvChip extends StatelessWidget {
  final String label;
  final bool ok;
  const _EnvChip(this.label, this.ok);

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(
        ok ? Icons.check_circle : Icons.warning_amber_rounded,
        size: 16,
        color: ok ? AppTheme.successGreen : AppTheme.warningAmber,
      ),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}
