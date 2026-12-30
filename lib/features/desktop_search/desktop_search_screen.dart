import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/desktop_search_service.dart';

/// Compact quick-search dialog triggered by Ctrl+Shift+Space.
class QuickDesktopSearchDialog extends ConsumerStatefulWidget {
  const QuickDesktopSearchDialog({super.key});

  @override
  ConsumerState<QuickDesktopSearchDialog> createState() =>
      _QuickDesktopSearchDialogState();
}

class _QuickDesktopSearchDialogState
    extends ConsumerState<QuickDesktopSearchDialog> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  List<SearchResultItem> _results = [];
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    setState(() => _searching = true);
    try {
      final res = await ref
          .read(desktopSearchServiceProvider)
          .search(
            q,
            filters: const SearchFilters(limit: 12),
            recordHistory: q.trim().length > 2,
          );
      if (mounted) setState(() => _results = res);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 120, vertical: 80),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: 680,
        height: 460,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                onChanged: _search,
                onSubmitted: _search,
                decoration: InputDecoration(
                  hintText: 'AI Desktop Search (Ctrl+Shift+Space)...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ),
            ),
            if (_searching) const LinearProgressIndicator(),
            Expanded(
              child: _results.isEmpty
                  ? const Center(
                      child: Text(
                        'Type a filename, phrase, or natural-language query.',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final r = _results[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.insert_drive_file_outlined,
                            size: 18,
                          ),
                          title: Text('${r.fileName}  (${r.matchType})'),
                          subtitle: Text(
                            r.filePath,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () {
                            Process.start('explorer.exe', [
                              '/select,',
                              r.filePath,
                            ]);
                            Navigator.pop(context);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full AI Desktop Search module inside WSAC.
class DesktopSearchScreen extends ConsumerStatefulWidget {
  const DesktopSearchScreen({super.key});

  @override
  ConsumerState<DesktopSearchScreen> createState() =>
      _DesktopSearchScreenState();
}

class _DesktopSearchScreenState extends ConsumerState<DesktopSearchScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _queryCtrl = TextEditingController();
  String _mode = 'hybrid';
  String _extFilter = 'All';
  String _dateFilter = 'All';
  String? _projectFilter;

  bool _searching = false;
  bool _indexing = false;
  String _indexStatus = '';

  List<SearchResultItem> _results = [];
  FilePreviewResult? _preview;
  String? _aiAnswer;
  List<IndexedDuplicateGroup> _duplicates = [];
  List<Map<String, Object?>> _history = [];
  List<Map<String, Object?>> _favorites = [];
  List<Map<String, Object?>> _exclusions = [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _refreshMeta();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshMeta() async {
    final svc = ref.read(desktopSearchServiceProvider);
    final hist = await svc.getHistory();
    final favs = await svc.getFavorites();
    final excl = await svc.getExclusions();
    if (mounted) {
      setState(() {
        _history = hist;
        _favorites = favs;
        _exclusions = excl;
      });
    }
    ref.invalidate(searchIndexStatsProvider);
  }

  Future<void> _runSearch() async {
    setState(() {
      _searching = true;
      _aiAnswer = null;
    });
    try {
      final svc = ref.read(desktopSearchServiceProvider);
      final res = await svc.search(
        _queryCtrl.text,
        filters: SearchFilters(
          mode: _mode,
          extension: _extFilter == 'All' ? null : _extFilter,
          modifiedRange: _dateFilter == 'All' ? null : _dateFilter,
          projectName: _projectFilter,
        ),
      );
      if (mounted) {
        setState(() {
          _results = res;
          _preview = null;
        });
      }
      await _refreshMeta();
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _askAi() async {
    final q = _queryCtrl.text.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);
    try {
      final ans = await ref
          .read(desktopSearchServiceProvider)
          .askSearchAssistant(q);
      if (mounted) setState(() => _aiAnswer = ans);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _runIndex() async {
    setState(() {
      _indexing = true;
      _indexStatus = 'Starting incremental index...';
    });
    try {
      final summary = await ref
          .read(desktopSearchServiceProvider)
          .indexRoots(
            onProgress: (m) {
              if (mounted) setState(() => _indexStatus = m);
            },
          );
      await _refreshMeta();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Indexed ${summary['indexed']} file(s), skipped ${summary['skipped']}, removed ${summary['deleted']}.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _indexing = false);
    }
  }

  Future<void> _loadDuplicates() async {
    final dupes = await ref
        .read(desktopSearchServiceProvider)
        .findIndexedDuplicates();
    if (mounted) setState(() => _duplicates = dupes);
  }

  Future<void> _previewItem(SearchResultItem item) async {
    try {
      final prev = await ref
          .read(desktopSearchServiceProvider)
          .previewFile(item.filePath);
      if (mounted) setState(() => _preview = prev);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Preview error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(searchIndexStatsProvider);
    final projects = ref.watch(projectsListProvider).asData?.value ?? const [];

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _queryCtrl,
                  onSubmitted: (_) => _runSearch(),
                  decoration: const InputDecoration(
                    hintText:
                        'Search files, code, docs, or ask naturally (e.g., "Find latest APK files")',
                    prefixIcon: Icon(Icons.search, size: 19),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _searching ? null : _runSearch,
                icon: const Icon(Icons.search, size: 17),
                label: const Text('Search'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _searching ? null : _askAi,
                icon: const Icon(Icons.auto_awesome, size: 17),
                label: const Text('Ask AI'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _indexing ? null : _runIndex,
                icon: const Icon(Icons.sync, size: 17),
                label: Text(_indexing ? 'Indexing...' : 'Index Now'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              DropdownButton<String>(
                value: _mode,
                items: const [
                  DropdownMenuItem(
                    value: 'hybrid',
                    child: Text('Mode: Hybrid'),
                  ),
                  DropdownMenuItem(value: 'exact', child: Text('Mode: Exact')),
                  DropdownMenuItem(value: 'fts5', child: Text('Mode: FTS5')),
                  DropdownMenuItem(
                    value: 'semantic',
                    child: Text('Mode: Semantic'),
                  ),
                ],
                onChanged: (v) => setState(() => _mode = v ?? 'hybrid'),
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _extFilter,
                items:
                    const [
                          'All',
                          '.dart',
                          '.ts',
                          '.php',
                          '.py',
                          '.js',
                          '.json',
                          '.sql',
                          '.md',
                          '.apk',
                          '.aab',
                          '.pdf',
                        ]
                        .map(
                          (e) => DropdownMenuItem(
                            value: e,
                            child: Text('Type: $e'),
                          ),
                        )
                        .toList(),
                onChanged: (v) => setState(() => _extFilter = v ?? 'All'),
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _dateFilter,
                items: const [
                  DropdownMenuItem(value: 'All', child: Text('Date: Any')),
                  DropdownMenuItem(value: 'today', child: Text('Today')),
                  DropdownMenuItem(value: '7d', child: Text('Last 7 Days')),
                  DropdownMenuItem(value: '30d', child: Text('Last 30 Days')),
                ],
                onChanged: (v) => setState(() => _dateFilter = v ?? 'All'),
              ),
              const SizedBox(width: 12),
              if (projects.isNotEmpty)
                DropdownButton<String?>(
                  value: _projectFilter,
                  hint: const Text('Project: All'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Project: All'),
                    ),
                    ...projects.map(
                      (pr) => DropdownMenuItem<String?>(
                        value: pr.name,
                        child: Text(pr.name),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _projectFilter = v),
                ),
              const Spacer(),
              statsAsync.maybeWhen(
                data: (s) => Text(
                  '${s.totalFiles} files · ${s.totalChunks} chunks · ${s.totalProjects} projects',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                orElse: () => const SizedBox.shrink(),
              ),
            ],
          ),
          if (_indexing || _searching) ...[
            const SizedBox(height: 6),
            const LinearProgressIndicator(),
            if (_indexing)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _indexStatus,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ),
          ],
          const SizedBox(height: 8),
          TabBar(
            controller: _tabs,
            onTap: (i) {
              if (i == 1) _loadDuplicates();
              if (i == 2 || i == 3) _refreshMeta();
            },
            tabs: const [
              Tab(text: 'Results & Preview'),
              Tab(text: 'Duplicates (SHA-256)'),
              Tab(text: 'History & Favorites'),
              Tab(text: 'Exclusions & Settings'),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildResultsTab(),
                _buildDuplicatesTab(),
                _buildHistoryTab(),
                _buildExclusionsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsTab() {
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: Card(
            child: _results.isEmpty && _aiAnswer == null
                ? const Center(
                    child: Text(
                      'No search results yet. Click "Index Now" to index your configured roots, then search.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : ListView(
                    children: [
                      if (_aiAnswer != null)
                        Container(
                          margin: const EdgeInsets.all(12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.seedBlue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: SelectableText(
                            _aiAnswer!,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ..._results.map(
                        (r) => ListTile(
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  r.fileName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              Chip(
                                label: Text(
                                  '${r.matchType} · ${(r.relevanceScore * 100).round()}%',
                                  style: const TextStyle(fontSize: 10),
                                ),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                              ),
                            ],
                          ),
                          subtitle: Text(
                            '${r.projectName != null ? "[${r.projectName}] " : ""}${r.filePath}\n'
                            '${formatBytes(r.sizeBytes)} · ${r.excerpt}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          isThreeLine: true,
                          onTap: () => _previewItem(r),
                          trailing: Wrap(
                            spacing: 2,
                            children: [
                              IconButton(
                                tooltip: 'Open File',
                                icon: const Icon(Icons.open_in_new, size: 17),
                                onPressed: () => Process.start('cmd.exe', [
                                  '/c',
                                  'start',
                                  '',
                                  r.filePath,
                                ]),
                              ),
                              IconButton(
                                tooltip: 'Open Folder',
                                icon: const Icon(Icons.folder_open, size: 17),
                                onPressed: () => Process.start('explorer.exe', [
                                  '/select,',
                                  r.filePath,
                                ]),
                              ),
                              IconButton(
                                tooltip: 'Copy Path',
                                icon: const Icon(Icons.copy, size: 17),
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: r.filePath),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Path copied.'),
                                    ),
                                  );
                                },
                              ),
                              IconButton(
                                tooltip: 'Add to Favorites',
                                icon: const Icon(Icons.star_border, size: 17),
                                onPressed: () async {
                                  await ref
                                      .read(desktopSearchServiceProvider)
                                      .addFavorite(
                                        label: r.fileName,
                                        filePath: r.filePath,
                                        type: 'file',
                                      );
                                  await _refreshMeta();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: _preview == null
                  ? const Center(
                      child: Text(
                        'Select a search result to preview safely (read-only).',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _preview!.fileName,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${formatBytes(_preview!.sizeBytes)} · ${_preview!.note}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                          ),
                        ),
                        const Divider(),
                        Expanded(
                          child: SingleChildScrollView(
                            child: SelectableText(
                              _preview!.content ?? _preview!.note,
                              style: const TextStyle(
                                fontFamily: 'Consolas',
                                fontSize: 11,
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
    );
  }

  Widget _buildDuplicatesTab() {
    return Card(
      child: _duplicates.isEmpty
          ? const Center(
              child: Text(
                'No duplicate indexed files detected (never deletes automatically).',
                style: TextStyle(color: Colors.grey),
              ),
            )
          : ListView.separated(
              itemCount: _duplicates.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final g = _duplicates[i];
                return ListTile(
                  title: Text(
                    '${p.basename(g.paths.first)} — ${g.paths.length} copies (${formatBytes(g.sizeBytes)})',
                  ),
                  subtitle: SelectableText(
                    g.paths.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontSize: 11,
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildHistoryTab() {
    return Row(
      children: [
        Expanded(
          child: Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Text(
                        'Search History',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(desktopSearchServiceProvider)
                              .clearHistory();
                          await _refreshMeta();
                        },
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: _history.length,
                    itemBuilder: (_, i) {
                      final h = _history[i];
                      return ListTile(
                        dense: true,
                        title: Text(h['query'] as String),
                        subtitle: Text(
                          '${h['search_mode']} · ${h['result_count']} results',
                        ),
                        onTap: () {
                          _queryCtrl.text = h['query'] as String;
                          _tabs.animateTo(0);
                          _runSearch();
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Favorites',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: _favorites.length,
                    itemBuilder: (_, i) {
                      final f = _favorites[i];
                      return ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.star,
                          size: 17,
                          color: Colors.amber,
                        ),
                        title: Text(f['label'] as String),
                        subtitle: Text(
                          f['file_path'] as String? ??
                              f['query'] as String? ??
                              '',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 17),
                          onPressed: () async {
                            await ref
                                .read(desktopSearchServiceProvider)
                                .removeFavorite(f['id'] as int);
                            await _refreshMeta();
                          },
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
    );
  }

  Widget _buildExclusionsTab() {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Privacy Exclusions (sensitive files, keys, .env & generated folders never indexed) · Shortcut: Ctrl+Shift+Space',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              itemCount: _exclusions.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final e = _exclusions[i];
                final isDefault = (e['is_default'] as int? ?? 0) == 1;
                return ListTile(
                  dense: true,
                  title: Text(
                    e['pattern'] as String,
                    style: const TextStyle(fontFamily: 'Consolas'),
                  ),
                  subtitle: Text(e['exclusion_type'] as String),
                  trailing: isDefault
                      ? const Chip(
                          label: Text(
                            'Default',
                            style: TextStyle(fontSize: 10),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.delete_outline, size: 17),
                          onPressed: () async {
                            await ref
                                .read(desktopSearchServiceProvider)
                                .removeExclusion(e['id'] as int);
                            await _refreshMeta();
                          },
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
