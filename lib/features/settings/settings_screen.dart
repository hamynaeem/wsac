import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../core/providers/app_providers.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _backupCtrl = TextEditingController();
  final _rootsCtrl = TextEditingController();
  final _aiUrlCtrl = TextEditingController();
  final _aiModelCtrl = TextEditingController();
  final _aiKeyCtrl = TextEditingController();
  bool _aiEnabled = true;
  String _aiProvider = 'local';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseServiceProvider);
    _backupCtrl.text = (await db.getSetting('backup_destination')) ??
        AppConstants.defaultBackupDestination;
    _rootsCtrl.text = (await db.getSetting('scan_roots')) ??
        AppConstants.defaultScanRoots.join('\n');
    _aiEnabled = ((await db.getSetting('ai_enabled')) ?? 'true') == 'true';
    _aiProvider = (await db.getSetting('ai_provider')) ?? 'local';
    _aiUrlCtrl.text = (await db.getSetting('ai_base_url')) ?? '';
    _aiModelCtrl.text = (await db.getSetting('ai_model')) ?? '';
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _save() async {
    final db = ref.read(databaseServiceProvider);
    await db.setSetting('backup_destination', _backupCtrl.text.trim());
    await db.setSetting('scan_roots', _rootsCtrl.text.trim());
    await db.setSetting('ai_enabled', _aiEnabled.toString());
    await db.setSetting('ai_provider', _aiProvider);
    await db.setSetting('ai_base_url', _aiUrlCtrl.text.trim());
    await db.setSetting('ai_model', _aiModelCtrl.text.trim());
    if (_aiKeyCtrl.text.trim().isNotEmpty) {
      await ref.read(aiAssistantServiceProvider).saveApiKey(_aiKeyCtrl.text.trim());
      _aiKeyCtrl.clear();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Settings saved securely.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Paths & Discovery', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _backupCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Default Backup Destination',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _rootsCtrl,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Project Scan Roots (one per line)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('AI Assistant & Security', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enable AI Assistant'),
                      subtitle: const Text('Disable to completely turn off AI features.'),
                      value: _aiEnabled,
                      onChanged: (v) => setState(() => _aiEnabled = v),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: _aiProvider,
                      items: const [
                        DropdownMenuItem(value: 'local', child: Text('Local Deterministic Fallback (No API needed)')),
                        DropdownMenuItem(value: 'openai_compatible', child: Text('External OpenAI-Compatible API')),
                      ],
                      onChanged: (v) => setState(() => _aiProvider = v ?? 'local'),
                      decoration: const InputDecoration(labelText: 'Provider'),
                    ),
                    if (_aiProvider == 'openai_compatible') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _aiUrlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'API Base URL',
                          hintText: 'https://api.openai.com/v1',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _aiModelCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Model Name',
                          hintText: 'gpt-4o-mini',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _aiKeyCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'API Key (stored encrypted via Windows DPAPI)',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.save, size: 18),
                label: const Text('Save Settings'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
