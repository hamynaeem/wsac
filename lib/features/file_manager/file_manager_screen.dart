import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../services/file_manager_service.dart';

class FileManagerScreen extends ConsumerStatefulWidget {
  const FileManagerScreen({super.key});

  @override
  ConsumerState<FileManagerScreen> createState() => _FileManagerScreenState();
}

class _FileManagerScreenState extends ConsumerState<FileManagerScreen> {
  final _pathCtrl = TextEditingController(
    text: FileManagerService.getDefaultDownloadsPath(),
  );
  List<PlannedFileMove> _preview = [];
  List<DuplicateGroup> _duplicates = [];
  String? _lastBatchId;
  bool _busy = false;

  Future<void> _previewOrganize() async {
    setState(() => _busy = true);
    try {
      final list = await ref
          .read(fileManagerServiceProvider)
          .previewOrganize(_pathCtrl.text.trim());
      if (mounted) setState(() => _preview = list);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _executeMoves() async {
    if (_preview.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm File Organization'),
        content: Text('Move ${_preview.length} file(s) into categorized subfolders? This can be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Move Files')),
        ],
      ),
    );
    if (ok != true) return;
    final batchId =
        await ref.read(fileManagerServiceProvider).executeMoves(_preview);
    setState(() {
      _lastBatchId = batchId;
      _preview = [];
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Files organized. Batch ID: $batchId')),
      );
    }
  }

  Future<void> _undoLast() async {
    if (_lastBatchId == null) return;
    final count =
        await ref.read(fileManagerServiceProvider).undoBatch(_lastBatchId!);
    setState(() => _lastBatchId = null);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Undid batch: restored $count file(s).')));
    }
  }

  Future<void> _findDupes() async {
    setState(() => _busy = true);
    try {
      final dupes = await ref
          .read(fileManagerServiceProvider)
          .findDuplicates(_pathCtrl.text.trim());
      if (mounted) setState(() => _duplicates = dupes);
    } finally {
      if (mounted) setState(() => _busy = false);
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
              Expanded(
                child: TextField(
                  controller: _pathCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Target Folder (project directories excluded)',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _previewOrganize,
                icon: const Icon(Icons.preview, size: 16),
                label: const Text('Preview Organize'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _findDupes,
                icon: const Icon(Icons.copy_all, size: 16),
                label: const Text('Find Duplicates'),
              ),
              if (_preview.isNotEmpty) ...[
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _executeMoves,
                  child: Text('Apply (${_preview.length})'),
                ),
              ],
              if (_lastBatchId != null) ...[
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _undoLast,
                  icon: const Icon(Icons.undo, size: 16),
                  label: const Text('Undo'),
                ),
              ],
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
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
                          child: Text('Move Preview', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: _preview.isEmpty
                              ? const Center(
                                  child: Text('Click "Preview Organize" to inspect moves.',
                                      style: TextStyle(color: Colors.grey)),
                                )
                              : ListView.separated(
                                  itemCount: _preview.length,
                                  separatorBuilder: (_, _) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final m = _preview[i];
                                    return ListTile(
                                      dense: true,
                                      title: Text(m.sourcePath.split('\\').last),
                                      subtitle: Text('→ ${m.category} (${formatBytes(m.sizeBytes)})'),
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
                          child: Text('SHA-256 Duplicates', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: _duplicates.isEmpty
                              ? const Center(
                                  child: Text('No duplicate groups detected.',
                                      style: TextStyle(color: Colors.grey)),
                                )
                              : ListView.separated(
                                  itemCount: _duplicates.length,
                                  separatorBuilder: (_, _) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final g = _duplicates[i];
                                    return ListTile(
                                      title: Text('${g.paths.length} identical files (${formatBytes(g.fileSize)})'),
                                      subtitle: Text(
                                        g.paths.join('\n'),
                                        style: const TextStyle(fontSize: 11, fontFamily: 'Consolas'),
                                      ),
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
