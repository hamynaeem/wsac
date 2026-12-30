import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  String _levelFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final logsAsync = ref.watch(logsProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            children: [
              const Text('Audit & Execution Logs (secrets redacted automatically)',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
              const Spacer(),
              DropdownButton<String>(
                value: _levelFilter,
                items: const ['all', 'info', 'warn', 'error']
                    .map((l) => DropdownMenuItem(value: l, child: Text(l.toUpperCase())))
                    .toList(),
                onChanged: (v) => setState(() => _levelFilter = v ?? 'all'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => ref.invalidate(logsProvider),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Card(
              child: logsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
                data: (logs) {
                  final filtered = _levelFilter == 'all'
                      ? logs
                      : logs.where((l) => l.level == _levelFilter).toList();
                  if (filtered.isEmpty) {
                    return const Center(
                      child: Text('No log entries match this filter.',
                          style: TextStyle(color: Colors.grey)),
                    );
                  }
                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final l = filtered[i];
                      final color = switch (l.level) {
                        'error' => AppTheme.dangerRed,
                        'warn' => AppTheme.warningAmber,
                        _ => AppTheme.accentTeal,
                      };
                      return ListTile(
                        dense: true,
                        leading: Chip(
                          label: Text(l.level.toUpperCase(),
                              style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700)),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                        title: Text(l.message, style: const TextStyle(fontSize: 12)),
                        subtitle: Text(
                          '${l.module} · ${l.createdAt.toLocal().toString().substring(0, 19)}'
                          '${l.details != null ? "\n${l.details}" : ""}',
                          style: const TextStyle(fontSize: 11, fontFamily: 'Consolas'),
                        ),
                      );
                    },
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
