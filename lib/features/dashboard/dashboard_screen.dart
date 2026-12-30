import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(dashboardStatsProvider);
    final sysAsync = ref.watch(latestSnapshotProvider);
    final logsAsync = ref.watch(logsProvider);
    final searchStats = ref.watch(searchIndexStatsProvider).asData?.value;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Windows Smart Automation Center',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Live operational overview — zero dummy data. Run discovery to index your projects.',
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => ref.read(navIndexProvider.notifier).go(2),
                icon: const Icon(Icons.radar, size: 18),
                label: const Text('Scan Projects'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          statsAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text('Failed to load stats: $e'),
            data: (s) {
              final snap = sysAsync.asData?.value;
              final freeDisk = snap == null || snap.disks.isEmpty
                  ? '—'
                  : snap.disks
                      .map((d) => '${d.drive} ${d.freeGb.toStringAsFixed(1)}G')
                      .join(' · ');

              final cards = [
                _KpiCard('Total Projects', '${s.totalProjects}',
                    Icons.folder_copy, AppTheme.seedBlue, () => ref.read(navIndexProvider.notifier).go(2)),
                _KpiCard('Indexed Files', '${searchStats?.totalFiles ?? 0}',
                    Icons.manage_search, AppTheme.accentTeal, () => ref.read(navIndexProvider.notifier).go(1)),
                _KpiCard('Running Services', '${s.runningServices}',
                    Icons.play_circle, AppTheme.successGreen, () => ref.read(navIndexProvider.notifier).go(3)),
                _KpiCard('Verified Backups', '${s.successfulBackups}',
                    Icons.verified_user, AppTheme.accentTeal, () => ref.read(navIndexProvider.notifier).go(4)),
                _KpiCard('Latest APK Build', s.latestApkBuild ?? 'None',
                    Icons.android, AppTheme.seedBlue, () => ref.read(navIndexProvider.notifier).go(5)),
                _KpiCard('GitHub Releases', '${s.githubReleases}',
                    Icons.rocket_launch, AppTheme.accentTeal, () => ref.read(navIndexProvider.notifier).go(6)),
                _KpiCard(
                    'CPU Usage',
                    snap != null ? '${snap.cpuPercent.toStringAsFixed(0)}%' : '—',
                    Icons.memory,
                    (snap?.cpuPercent ?? 0) > 85 ? AppTheme.dangerRed : AppTheme.seedBlue,
                    () => ref.read(navIndexProvider.notifier).go(7)),
                _KpiCard(
                    'RAM Usage',
                    snap != null ? '${snap.ramPercent.toStringAsFixed(0)}%' : '—',
                    Icons.developer_board,
                    (snap?.ramPercent ?? 0) > 85 ? AppTheme.warningAmber : AppTheme.accentTeal,
                    () => ref.read(navIndexProvider.notifier).go(7)),
                _KpiCard('Disk Free', freeDisk, Icons.storage,
                    AppTheme.warningAmber, () => ref.read(navIndexProvider.notifier).go(7)),
                _KpiCard('Pending Updates', '${s.pendingUpdates}',
                    Icons.system_update, AppTheme.warningAmber, () => ref.read(navIndexProvider.notifier).go(9)),
                _KpiCard('Scheduled Tasks', '${s.scheduledTasks}',
                    Icons.schedule, AppTheme.seedBlue, () => ref.read(navIndexProvider.notifier).go(11)),
              ];

              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: cards
                    .map((c) => SizedBox(width: 220, child: c))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Recent Activity Timeline',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => ref.read(navIndexProvider.notifier).go(12),
                        child: const Text('View All Logs'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  logsAsync.when(
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Text('Error loading logs: $e'),
                    data: (logs) {
                      if (logs.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              'No activity recorded yet. Start by scanning projects or checking system metrics.',
                              style: TextStyle(color: Colors.grey),
                            ),
                          ),
                        );
                      }
                      return Column(
                        children: logs.take(8).map((log) {
                          final color = switch (log.level) {
                            'error' => AppTheme.dangerRed,
                            'warn' => AppTheme.warningAmber,
                            _ => AppTheme.accentTeal,
                          };
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.circle, size: 10, color: color),
                            title: Text(
                              log.message,
                              style: const TextStyle(fontSize: 13),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${log.module} · ${log.createdAt.toLocal().toString().substring(0, 19)}',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _KpiCard(this.title, this.value, this.icon, this.color, this.onTap);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 18, color: color),
                  ),
                  const Spacer(),
                  const Icon(Icons.chevron_right, size: 16, color: Colors.grey),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                value,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                title,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
