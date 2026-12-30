import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class UpdatesScreen extends ConsumerStatefulWidget {
  const UpdatesScreen({super.key});

  @override
  ConsumerState<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends ConsumerState<UpdatesScreen> {
  bool _scanning = false;

  Future<void> _scan() async {
    setState(() => _scanning = true);
    try {
      await ref.read(updateManagerServiceProvider).scanInstalledTools();
      ref.invalidate(softwareInventoryProvider);
      ref.invalidate(logsProvider);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invAsync = ref.watch(softwareInventoryProvider);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Detected development tool versions (no silent or automatic major upgrades).',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
              ),
              FilledButton.icon(
                onPressed: _scanning ? null : _scan,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(_scanning ? 'Scanning...' : 'Scan Installed Tools'),
              ),
            ],
          ),
          if (_scanning) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: Card(
              child: invAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
                data: (tools) {
                  if (tools.isEmpty) {
                    return const Center(
                      child: Text('Click "Scan Installed Tools" to check SDK versions.',
                          style: TextStyle(color: Colors.grey)),
                    );
                  }
                  return ListView.separated(
                    itemCount: tools.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final t = tools[i];
                      final ok = t.status == 'installed';
                      return ListTile(
                        leading: Icon(
                          ok ? Icons.check_circle : Icons.cancel_outlined,
                          color: ok ? AppTheme.successGreen : AppTheme.warningAmber,
                        ),
                        title: Text(t.toolName, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          '${t.installedVersion ?? "Not found"}  ·  ${t.compatibilityNote ?? ""}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: Text(t.status.toUpperCase(),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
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
