import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../core/constants/app_constants.dart';
import '../core/database/database_service.dart';
import '../core/security/command_validator.dart';

class SearchResultItem {
  final int fileId;
  final String filePath;
  final String fileName;
  final String extension;
  final String? projectName;
  final int sizeBytes;
  final DateTime modifiedAt;
  final String excerpt;
  final double relevanceScore;
  final String matchType; // 'exact', 'fts5', 'semantic', 'hybrid'
  final bool isBinary;

  const SearchResultItem({
    required this.fileId,
    required this.filePath,
    required this.fileName,
    required this.extension,
    this.projectName,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.excerpt,
    required this.relevanceScore,
    required this.matchType,
    this.isBinary = false,
  });
}

class SearchFilters {
  final String? projectName;
  final String? extension;
  final String? modifiedRange; // 'today', '7d', '30d'
  final String? folderPrefix;
  final int? minSizeBytes;
  final int? maxSizeBytes;
  final bool exactFilename;
  final String mode; // 'hybrid', 'exact', 'fts5', 'semantic'
  final int limit;
  final int offset;

  const SearchFilters({
    this.projectName,
    this.extension,
    this.modifiedRange,
    this.folderPrefix,
    this.minSizeBytes,
    this.maxSizeBytes,
    this.exactFilename = false,
    this.mode = 'hybrid',
    this.limit = 50,
    this.offset = 0,
  });
}

class SearchIndexStats {
  final int totalFiles;
  final int totalProjects;
  final int totalChunks;
  final int pendingJobs;
  final int errorCount;
  final DateTime? lastIndexedAt;

  const SearchIndexStats({
    this.totalFiles = 0,
    this.totalProjects = 0,
    this.totalChunks = 0,
    this.pendingJobs = 0,
    this.errorCount = 0,
    this.lastIndexedAt,
  });
}

class IndexedDuplicateGroup {
  final String sha256;
  final int sizeBytes;
  final List<String> paths;

  const IndexedDuplicateGroup({
    required this.sha256,
    required this.sizeBytes,
    required this.paths,
  });
}

class FilePreviewResult {
  final String filePath;
  final String fileName;
  final String extension;
  final int sizeBytes;
  final DateTime modifiedAt;
  final bool isText;
  final String? content;
  final String note;

  const FilePreviewResult({
    required this.filePath,
    required this.fileName,
    required this.extension,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.isText,
    this.content,
    required this.note,
  });
}

/// Local-first hybrid AI Desktop Search engine integrated with WASC SQLite (FTS5 +
/// local hashed semantic embeddings + SHA-256 incremental indexing).
class DesktopSearchService {
  static const int defaultMaxTextBytes = 2 * 1024 * 1024; // 2 MB text content cap
  static const int defaultChunkSize = 1200;
  static const int embeddingDims = 128;
  static const String localEmbeddingModel = 'wsac-local-ngram-v1';

  static const Set<String> textExtensions = {
    '.dart', '.ts', '.tsx', '.js', '.jsx', '.mjs', '.cjs',
    '.php', '.py', '.java', '.kt', '.swift', '.cs', '.cpp', '.c', '.h',
    '.sql', '.html', '.htm', '.css', '.scss', '.sass',
    '.json', '.xml', '.yaml', '.yml', '.toml', '.ini', '.conf',
    '.md', '.txt', '.csv', '.log', '.gradle', '.kts', '.sh', '.ps1', '.bat',
  };

  static const Set<String> binaryTrackExtensions = {
    '.pdf', '.docx', '.doc', '.xlsx', '.pptx', '.apk', '.aab', '.zip',
  };

  static const Set<String> ocrEligibleExtensions = {
    '.png', '.jpg', '.jpeg', '.pdf',
  };

  final DatabaseService _db;
  bool _cancelRequested = false;
  bool _paused = false;

  DesktopSearchService(this._db);

  void requestCancel() => _cancelRequested = true;
  void pause() => _paused = true;
  void resume() => _paused = false;
  bool get isPaused => _paused;

  Future<List<String>> getSearchRoots() async {
    final custom = await _db.getSetting('search_roots');
    if (custom != null && custom.trim().isNotEmpty) {
      return custom
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    final scanRoots = await _db.getSetting('scan_roots');
    if (scanRoots != null && scanRoots.trim().isNotEmpty) {
      return scanRoots
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return AppConstants.defaultScanRoots;
  }

  Future<void> setSearchRoots(List<String> roots) async {
    await _db.setSetting('search_roots', roots.join('\n'));
  }

  Future<List<Map<String, Object?>>> getExclusions() async {
    final db = await _db.database;
    return db.query('search_exclusions', orderBy: 'exclusion_type ASC, pattern ASC');
  }

  Future<void> addExclusion(String pattern, String type) async {
    final db = await _db.database;
    await db.insert('search_exclusions', {
      'pattern': pattern.trim(),
      'exclusion_type': type,
      'enabled': 1,
      'is_default': 0,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> removeExclusion(int id) async {
    final db = await _db.database;
    await db.delete('search_exclusions', where: 'id = ?', whereArgs: [id]);
  }

  Future<SearchIndexStats> getStats() async {
    final db = await _db.database;
    int count(List<Map<String, Object?>> r) =>
        r.isEmpty ? 0 : (r.first.values.first as int? ?? 0);

    final totalFiles = count(await db.rawQuery('SELECT COUNT(*) FROM indexed_files'));
    final totalProjects = count(await db.rawQuery(
        'SELECT COUNT(DISTINCT project_name) FROM indexed_files WHERE project_name IS NOT NULL'));
    final totalChunks = count(await db.rawQuery('SELECT COUNT(*) FROM indexed_chunks'));
    final pendingJobs = count(await db.rawQuery(
        "SELECT COUNT(*) FROM indexing_jobs WHERE status = 'running' OR status = 'pending'"));
    final errorCount = count(await db.rawQuery(
        "SELECT COUNT(*) FROM indexed_files WHERE index_status = 'error'"));
    final lastRow = await db.rawQuery(
        'SELECT MAX(indexed_at) as last_at FROM indexed_files');
    final lastAt = lastRow.isEmpty
        ? null
        : DateTime.tryParse(lastRow.first['last_at'] as String? ?? '');

    return SearchIndexStats(
      totalFiles: totalFiles,
      totalProjects: totalProjects,
      totalChunks: totalChunks,
      pendingJobs: pendingJobs,
      errorCount: errorCount,
      lastIndexedAt: lastAt,
    );
  }

  /// Incrementally indexes all configured roots using SHA-256 change detection.
  /// Detects new, modified, and deleted files; skips unchanged files.
  Future<Map<String, int>> indexRoots({
    List<String>? explicitRoots,
    void Function(String status)? onProgress,
  }) async {
    _cancelRequested = false;
    _paused = false;

    final roots = explicitRoots ?? await getSearchRoots();
    final maxSizeStr = await _db.getSetting('search_max_file_bytes');
    final maxTextBytes = int.tryParse(maxSizeStr ?? '') ?? defaultMaxTextBytes;
    final ocrEnabled = ((await _db.getSetting('search_ocr_enabled')) ?? 'false') == 'true';

    final db = await _db.database;
    final exclRows = await db.query('search_exclusions', where: 'enabled = 1');
    final exclFolders = <String>{...AppConstants.ignoredDirectories};
    final exclExts = <String>{...AppConstants.sensitiveExtensions};
    final exclNames = <String>{};
    for (final r in exclRows) {
      final pat = (r['pattern'] as String).toLowerCase();
      final type = r['exclusion_type'] as String;
      if (type == 'folder') exclFolders.add(pat);
      if (type == 'extension') exclExts.add(pat);
      if (type == 'filename') exclNames.add(pat);
    }

    // Map known project paths from WASC Project Manager for project tagging.
    final projRows = await db.query('projects', columns: ['id', 'name', 'path']);
    final projects = projRows
        .map((r) => (
              id: r['id'] as int,
              name: r['name'] as String,
              path: p.normalize(r['path'] as String).toLowerCase(),
            ))
        .toList()
      ..sort((a, b) => b.path.length.compareTo(a.path.length));

    int totalScanned = 0;
    int indexedCount = 0;
    int skippedCount = 0;
    int deletedCount = 0;
    int errorCount = 0;

    for (final root in roots) {
      if (_cancelRequested) break;
      final safe = CommandValidator.validateSafePath(root);
      if (!safe.isValid) {
        await _db.log('desktop_search', 'warn', 'Skipped protected search root: $root');
        continue;
      }
      final dir = Directory(root);
      if (!await dir.exists()) continue;

      final jobId = await db.insert('indexing_jobs', {
        'root_path': root,
        'status': 'running',
        'started_at': DateTime.now().toIso8601String(),
      });

      final seenPaths = <String>{};
      final stack = <Directory>[dir];

      while (stack.isNotEmpty) {
        if (_cancelRequested) break;
        while (_paused && !_cancelRequested) {
          await Future.delayed(const Duration(milliseconds: 200));
        }

        final current = stack.removeLast();
        List<FileSystemEntity> entries;
        try {
          entries = await current.list(followLinks: false).toList();
        } catch (_) {
          errorCount++;
          continue;
        }

        for (final entity in entries) {
          if (_cancelRequested) break;
          if (CommandValidator.isSymlink(entity.path)) continue;

          if (entity is Directory) {
            final name = p.basename(entity.path).toLowerCase();
            if (exclFolders.contains(name)) continue;
            stack.add(entity);
            continue;
          }

          if (entity is! File) continue;
          totalScanned++;

          final normPath = p.normalize(entity.path);
          final fileName = p.basename(normPath);
          final lowerName = fileName.toLowerCase();
          final ext = p.extension(lowerName);

          // Strict privacy exclusions.
          if (exclNames.contains(lowerName) ||
              exclExts.contains(ext) ||
              CommandValidator.isSensitiveFile(normPath)) {
            skippedCount++;
            continue;
          }

          final isText = textExtensions.contains(ext);
          final isTrackedBinary = binaryTrackExtensions.contains(ext);
          final isOcr = ocrEnabled && ocrEligibleExtensions.contains(ext);
          if (!isText && !isTrackedBinary && !isOcr) {
            skippedCount++;
            continue;
          }

          seenPaths.add(normPath);

          try {
            final stat = await entity.stat();
            final existing = await db.query(
              'indexed_files',
              columns: ['id', 'sha256', 'size_bytes', 'modified_at'],
              where: 'file_path = ?',
              whereArgs: [normPath],
              limit: 1,
            );

            final shouldHash = stat.size <= 50 * 1024 * 1024;
            final hash = shouldHash ? await _computeSha256(entity) : null;

            if (existing.isNotEmpty) {
              final oldHash = existing.first['sha256'] as String?;
              final oldSize = existing.first['size_bytes'] as int? ?? -1;
              if ((hash != null && oldHash == hash) ||
                  (hash == null && oldSize == stat.size)) {
                skippedCount++;
                continue;
              }
            }

            // Match project owner.
            final lowerFull = normPath.toLowerCase();
            int? projId;
            String? projName;
            for (final pr in projects) {
              if (lowerFull == pr.path || lowerFull.startsWith('${pr.path}\\')) {
                projId = pr.id;
                projName = pr.name;
                break;
              }
            }

            final nowIso = DateTime.now().toIso8601String();
            final ocrStatus = isOcr ? 'pending_ocr' : 'not_applicable';

            int fileId;
            if (existing.isEmpty) {
              fileId = await db.insert('indexed_files', {
                'file_path': normPath,
                'file_name': fileName,
                'extension': ext,
                'folder_path': p.dirname(normPath),
                'project_id': projId,
                'project_name': projName,
                'size_bytes': stat.size,
                'modified_at': stat.modified.toIso8601String(),
                'sha256': hash,
                'is_binary': isText ? 0 : 1,
                'ocr_status': ocrStatus,
                'index_status': 'indexed',
                'indexed_at': nowIso,
              });
            } else {
              fileId = existing.first['id'] as int;
              await db.update(
                'indexed_files',
                {
                  'file_name': fileName,
                  'extension': ext,
                  'folder_path': p.dirname(normPath),
                  'project_id': projId,
                  'project_name': projName,
                  'size_bytes': stat.size,
                  'modified_at': stat.modified.toIso8601String(),
                  'sha256': hash,
                  'is_binary': isText ? 0 : 1,
                  'ocr_status': ocrStatus,
                  'index_status': 'indexed',
                  'error_message': null,
                  'indexed_at': nowIso,
                },
                where: 'id = ?',
                whereArgs: [fileId],
              );
              await db.delete('indexed_chunks', where: 'file_id = ?', whereArgs: [fileId]);
              await db.delete('embedding_metadata', where: 'file_id = ?', whereArgs: [fileId]);
              await db.delete('search_index', where: 'file_id = ?', whereArgs: [fileId]);
            }

            // Read & chunk text content safely.
            String indexedText = '';
            if (isText && stat.size <= maxTextBytes) {
              try {
                final raw = await entity.readAsString(encoding: utf8);
                indexedText = CommandValidator.redactSecrets(raw);
              } catch (_) {
                try {
                  indexedText = CommandValidator.redactSecrets(
                    await entity.readAsString(encoding: latin1),
                  );
                } catch (_) {
                  indexedText = '';
                }
              }
            }

            if (indexedText.isNotEmpty) {
              final chunks = _chunkText(indexedText, defaultChunkSize);
              for (var idx = 0; idx < chunks.length; idx++) {
                final chunk = chunks[idx];
                final chunkId = await db.insert('indexed_chunks', {
                  'file_id': fileId,
                  'chunk_index': idx,
                  'content': chunk,
                  'token_count': chunk.split(RegExp(r'\s+')).length,
                  'created_at': nowIso,
                });
                final vec = computeLocalEmbedding(chunk);
                await db.insert('embedding_metadata', {
                  'chunk_id': chunkId,
                  'file_id': fileId,
                  'model_name': localEmbeddingModel,
                  'vector_json': jsonEncode(vec),
                  'dimensions': vec.length,
                  'created_at': nowIso,
                });
              }
            }

            // Insert into SQLite FTS5 virtual table.
            await db.insert('search_index', {
              'file_id': fileId,
              'file_name': fileName,
              'file_path': normPath,
              'project_name': projName ?? '',
              'content': indexedText.isEmpty ? fileName : indexedText,
            });

            indexedCount++;
            if (indexedCount % 25 == 0) {
              onProgress?.call('Indexed $indexedCount file(s): $fileName');
            }
          } catch (e) {
            errorCount++;
            await _db.log(
              'desktop_search',
              'warn',
              'Failed to index $fileName: $e',
            );
          }
        }
      }

      // Remove deleted files belonging to this root.
      if (!_cancelRequested) {
        final normRoot = p.normalize(root).toLowerCase();
        final existingUnderRoot = await db.query(
          'indexed_files',
          columns: ['id', 'file_path'],
        );
        for (final row in existingUnderRoot) {
          final fp = row['file_path'] as String;
          final lowerFp = fp.toLowerCase();
          if (lowerFp == normRoot || lowerFp.startsWith('$normRoot\\')) {
            if (!seenPaths.contains(fp) && !File(fp).existsSync()) {
              final fid = row['id'] as int;
              await db.delete('search_index', where: 'file_id = ?', whereArgs: [fid]);
              await db.delete('indexed_files', where: 'id = ?', whereArgs: [fid]);
              deletedCount++;
            }
          }
        }
      }

      await db.update(
        'indexing_jobs',
        {
          'status': _cancelRequested ? 'cancelled' : 'completed',
          'total_scanned': totalScanned,
          'indexed_count': indexedCount,
          'skipped_count': skippedCount,
          'deleted_count': deletedCount,
          'error_count': errorCount,
          'completed_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [jobId],
      );
    }

    await _db.log(
      'desktop_search',
      'info',
      'Indexing finished: $indexedCount indexed, $skippedCount unchanged/excluded, '
      '$deletedCount removed, $errorCount errors.',
    );

    return {
      'scanned': totalScanned,
      'indexed': indexedCount,
      'skipped': skippedCount,
      'deleted': deletedCount,
      'errors': errorCount,
    };
  }

  /// Hybrid search combining Exact Filename, SQLite FTS5, and Local Semantic Embeddings.
  Future<List<SearchResultItem>> search(
    String rawQuery, {
    SearchFilters filters = const SearchFilters(),
    bool recordHistory = true,
  }) async {
    final db = await _db.database;
    final trimmed = rawQuery.trim();

    // Parse simple natural language cues into filters if not explicitly provided.
    final effective = _applyNaturalLanguageHints(trimmed, filters);
    final queryTerms = _cleanQueryTerms(trimmed);

    final scores = <int, double>{};
    final matchTypes = <int, String>{};
    final excerpts = <int, String>{};

    // A. Exact / Filename matching
    if (effective.mode == 'hybrid' ||
        effective.mode == 'exact' ||
        effective.exactFilename ||
        trimmed.isEmpty) {
      final where = <String>[];
      final args = <Object?>[];
      if (trimmed.isNotEmpty) {
        if (effective.exactFilename) {
          where.add('LOWER(file_name) = LOWER(?)');
          args.add(trimmed);
        } else {
          where.add('(LOWER(file_name) LIKE ? OR LOWER(file_path) LIKE ?)');
          args.add('%${trimmed.toLowerCase()}%');
          args.add('%${trimmed.toLowerCase()}%');
        }
      }
      _appendFilterClauses(effective, where, args);
      final sql = 'SELECT id, file_name, file_path FROM indexed_files'
          '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}'
          ' ORDER BY modified_at DESC LIMIT 200';
      final rows = await db.rawQuery(sql, args);
      for (final r in rows) {
        final id = r['id'] as int;
        final name = (r['file_name'] as String).toLowerCase();
        final boost = name == trimmed.toLowerCase()
            ? 1.0
            : name.contains(trimmed.toLowerCase())
                ? 0.85
                : 0.55;
        scores[id] = (scores[id] ?? 0) + (trimmed.isEmpty ? 0.5 : boost);
        matchTypes[id] = 'exact';
      }
    }

    // B. SQLite FTS5 Full-Text & Phrase Search
    if ((effective.mode == 'hybrid' || effective.mode == 'fts5') &&
        queryTerms.isNotEmpty) {
      final ftsQuery = _buildFtsQuery(trimmed, queryTerms);
      if (ftsQuery.isNotEmpty) {
        try {
          final rows = await db.rawQuery('''
            SELECT file_id,
                   snippet(search_index, 4, '[', ']', '...', 18) AS snip,
                   bm25(search_index) AS rank
            FROM search_index
            WHERE search_index MATCH ?
            ORDER BY rank
            LIMIT 120
          ''', [ftsQuery]);
          for (final r in rows) {
            final id = r['file_id'] as int;
            final rank = (r['rank'] as num? ?? 0).toDouble().abs();
            final norm = 1.0 / (1.0 + rank * 0.25);
            scores[id] = (scores[id] ?? 0) + (norm * 0.9);
            excerpts[id] = (r['snip'] as String? ?? '').replaceAll('\n', ' ');
            matchTypes[id] = matchTypes.containsKey(id) ? 'hybrid' : 'fts5';
          }
        } catch (_) {
          // Malformed FTS query fallback gracefully to exact/semantic.
        }
      }
    }

    // C. Local Semantic Vector Similarity Search
    if ((effective.mode == 'hybrid' || effective.mode == 'semantic') &&
        trimmed.isNotEmpty) {
      final queryVec = computeLocalEmbedding(trimmed);
      final embRows = await db.query(
        'embedding_metadata',
        columns: ['file_id', 'chunk_id', 'vector_json'],
        limit: 1500,
      );
      final bestByFile = <int, (double sim, int chunkId)>{};
      for (final r in embRows) {
        final fid = r['file_id'] as int;
        final cid = r['chunk_id'] as int;
        final rawVec = r['vector_json'] as String;
        final vec = (jsonDecode(rawVec) as List)
            .map((e) => (e as num).toDouble())
            .toList();
        final sim = cosineSimilarity(queryVec, vec);
        if (sim < 0.15) continue;
        final prev = bestByFile[fid];
        if (prev == null || sim > prev.$1) {
          bestByFile[fid] = (sim, cid);
        }
      }
      for (final entry in bestByFile.entries) {
        final fid = entry.key;
        final sim = entry.value.$1;
        scores[fid] = (scores[fid] ?? 0) + (sim * 0.75);
        matchTypes[fid] = matchTypes.containsKey(fid) ? 'hybrid' : 'semantic';
        if (!excerpts.containsKey(fid)) {
          final ch = await db.query(
            'indexed_chunks',
            columns: ['content'],
            where: 'id = ?',
            whereArgs: [entry.value.$2],
            limit: 1,
          );
          if (ch.isNotEmpty) {
            final text = (ch.first['content'] as String).replaceAll('\n', ' ');
            excerpts[fid] = text.length > 180 ? '${text.substring(0, 180)}...' : text;
          }
        }
      }
    }

    if (scores.isEmpty) {
      if (recordHistory && trimmed.isNotEmpty) {
        await _saveHistory(trimmed, effective.mode, 0);
      }
      return const [];
    }

    // Fetch metadata & apply remaining filters.
    final ids = scores.keys.toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final where = <String>['id IN ($placeholders)'];
    final args = <Object?>[...ids];
    _appendFilterClauses(effective, where, args);

    final metaRows = await db.rawQuery(
      'SELECT * FROM indexed_files WHERE ${where.join(' AND ')}',
      args,
    );

    final results = <SearchResultItem>[];
    final now = DateTime.now();
    for (final row in metaRows) {
      final fid = row['id'] as int;
      final mod = DateTime.tryParse(row['modified_at'] as String? ?? '') ?? now;
      final ageDays = now.difference(mod).inDays;
      final recencyBoost = ageDays <= 1
          ? 0.15
          : ageDays <= 7
              ? 0.08
              : ageDays <= 30
                  ? 0.04
                  : 0.0;
      final totalScore = ((scores[fid] ?? 0) + recencyBoost);

      results.add(SearchResultItem(
        fileId: fid,
        filePath: row['file_path'] as String,
        fileName: row['file_name'] as String,
        extension: row['extension'] as String,
        projectName: row['project_name'] as String?,
        sizeBytes: row['size_bytes'] as int? ?? 0,
        modifiedAt: mod,
        excerpt: excerpts[fid] ?? (row['file_path'] as String),
        relevanceScore: totalScore,
        matchType: matchTypes[fid] ?? 'exact',
        isBinary: (row['is_binary'] as int? ?? 0) == 1,
      ));
    }

    results.sort((a, b) => b.relevanceScore.compareTo(a.relevanceScore));
    final paged = results.skip(effective.offset).take(effective.limit).toList();

    if (recordHistory && trimmed.isNotEmpty) {
      await _saveHistory(trimmed, effective.mode, results.length);
    }
    return paged;
  }

  /// Safe read-only file preview (never executes files or scripts).
  Future<FilePreviewResult> previewFile(String filePath) async {
    final safe = CommandValidator.validateSafePath(filePath);
    if (!safe.isValid) throw Exception(safe.reason);

    final file = File(filePath);
    if (!await file.exists()) throw Exception('File not found: $filePath');
    final stat = await file.stat();
    final name = p.basename(filePath);
    final ext = p.extension(name).toLowerCase();

    if (CommandValidator.isSensitiveFile(filePath)) {
      return FilePreviewResult(
        filePath: filePath,
        fileName: name,
        extension: ext,
        sizeBytes: stat.size,
        modifiedAt: stat.modified,
        isText: false,
        note: 'Preview blocked: sensitive file excluded by WSAC privacy policy.',
      );
    }

    if (!textExtensions.contains(ext)) {
      return FilePreviewResult(
        filePath: filePath,
        fileName: name,
        extension: ext,
        sizeBytes: stat.size,
        modifiedAt: stat.modified,
        isText: false,
        note: 'Binary or document format ($ext). Use "Open File" to view externally.',
      );
    }

    final maxPreview = 200 * 1024;
    final bytes = await file.openRead(0, math.min(stat.size, maxPreview)).fold<List<int>>(
          [],
          (acc, chunk) => acc..addAll(chunk),
        );
    final decoded = CommandValidator.redactSecrets(
      utf8.decode(bytes, allowMalformed: true),
    );
    return FilePreviewResult(
      filePath: filePath,
      fileName: name,
      extension: ext,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
      isText: true,
      content: decoded,
      note: stat.size > maxPreview
          ? 'Showing first 200 KB of file (read-only preview).'
          : 'Read-only preview.',
    );
  }

  /// Detects duplicate indexed files using SHA-256 hashes (never deletes files).
  Future<List<IndexedDuplicateGroup>> findIndexedDuplicates() async {
    final db = await _db.database;
    final dupHashes = await db.rawQuery('''
      SELECT sha256, MAX(size_bytes) as size_bytes, COUNT(*) as cnt
      FROM indexed_files
      WHERE sha256 IS NOT NULL AND size_bytes > 0
      GROUP BY sha256
      HAVING cnt >= 2
      ORDER BY size_bytes DESC
      LIMIT 100
    ''');
    final groups = <IndexedDuplicateGroup>[];
    for (final row in dupHashes) {
      final hash = row['sha256'] as String;
      final size = row['size_bytes'] as int? ?? 0;
      final fileRows = await db.query(
        'indexed_files',
        columns: ['file_path'],
        where: 'sha256 = ?',
        whereArgs: [hash],
      );
      groups.add(IndexedDuplicateGroup(
        sha256: hash,
        sizeBytes: size,
        paths: fileRows.map((r) => r['file_path'] as String).toList(),
      ));
    }
    return groups;
  }

  /// Grounded AI Search Assistant: searches indexed content FIRST and answers with real paths.
  Future<String> askSearchAssistant(String question) async {
    final results = await search(question, filters: const SearchFilters(limit: 8));
    if (results.isEmpty) {
      return 'No verified matches found in the local search index for "$question". '
          'Try indexing your project folders first or using broader keywords.';
    }
    final buf = StringBuffer()
      ..writeln('Verified matches from your local index for "$question":')
      ..writeln();
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      buf.writeln(
        '${i + 1}. **${r.fileName}**'
        '${r.projectName != null ? " (${r.projectName})" : ""} — '
        'score ${(r.relevanceScore * 100).round()}%\n'
        '   Path: `${r.filePath}`\n'
        '   Excerpt: ${r.excerpt}',
      );
    }
    return buf.toString();
  }

  // History & Favorites
  Future<List<Map<String, Object?>>> getHistory({int limit = 25}) async {
    final db = await _db.database;
    return db.query('search_history', orderBy: 'id DESC', limit: limit);
  }

  Future<void> clearHistory() async {
    final db = await _db.database;
    await db.delete('search_history');
  }

  Future<List<Map<String, Object?>>> getFavorites() async {
    final db = await _db.database;
    return db.query('search_favorites', orderBy: 'id DESC');
  }

  Future<void> addFavorite({
    required String label,
    String? query,
    String? filePath,
    String type = 'file',
  }) async {
    final db = await _db.database;
    await db.insert('search_favorites', {
      'label': label,
      'query': query,
      'file_path': filePath,
      'favorite_type': type,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> removeFavorite(int id) async {
    final db = await _db.database;
    await db.delete('search_favorites', where: 'id = ?', whereArgs: [id]);
  }

  /// Deterministic local n-gram embedding (128-dim L2-normalized vector).
  /// Runs 100% offline with zero API keys or external downloads.
  static List<double> computeLocalEmbedding(String text) {
    final vec = List<double>.filled(embeddingDims, 0.0);
    final tokens = text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9_]+'))
        .where((t) => t.length >= 2);
    for (final token in tokens) {
      // Word token hash
      final h1 = _fnv1a(token) % embeddingDims;
      vec[h1] += 1.5;
      // Character 3-grams for partial/morphological matching
      if (token.length >= 3) {
        for (var i = 0; i <= token.length - 3; i++) {
          final gram = token.substring(i, i + 3);
          final h2 = _fnv1a(gram) % embeddingDims;
          vec[h2] += 0.6;
        }
      }
    }
    var normSq = 0.0;
    for (final v in vec) {
      normSq += v * v;
    }
    if (normSq > 0) {
      final inv = 1.0 / math.sqrt(normSq);
      for (var i = 0; i < vec.length; i++) {
        vec[i] = double.parse((vec[i] * inv).toStringAsFixed(5));
      }
    }
    return vec;
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.length != b.length) return 0.0;
    var dot = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
    }
    return dot;
  }

  static int _fnv1a(String s) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < s.length; i++) {
      hash ^= s.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  List<String> _chunkText(String text, int chunkSize) {
    final chunks = <String>[];
    for (var i = 0; i < text.length; i += chunkSize) {
      final end = math.min(i + chunkSize, text.length);
      chunks.add(text.substring(i, end));
      if (chunks.length >= 40) break; // Safety cap per file
    }
    return chunks;
  }

  Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  SearchFilters _applyNaturalLanguageHints(String query, SearchFilters base) {
    final lower = query.toLowerCase();
    String? ext = base.extension;
    String? range = base.modifiedRange;

    if (ext == null) {
      if (lower.contains('apk')) {
        ext = '.apk';
      } else if (lower.contains('aab')) {
        ext = '.aab';
      } else if (lower.contains('.dart') || lower.contains('dart file')) {
        ext = '.dart';
      } else if (lower.contains('.php') || lower.contains('php file')) {
        ext = '.php';
      }
    }
    if (range == null) {
      if (lower.contains('today')) {
        range = 'today';
      } else if (lower.contains('recent') || lower.contains('last 7')) {
        range = '7d';
      } else if (lower.contains('last 30') || lower.contains('this month')) {
        range = '30d';
      }
    }
    return SearchFilters(
      projectName: base.projectName,
      extension: ext,
      modifiedRange: range,
      folderPrefix: base.folderPrefix,
      minSizeBytes: base.minSizeBytes,
      maxSizeBytes: base.maxSizeBytes,
      exactFilename: base.exactFilename,
      mode: base.mode,
      limit: base.limit,
      offset: base.offset,
    );
  }

  void _appendFilterClauses(
    SearchFilters f,
    List<String> where,
    List<Object?> args,
  ) {
    if (f.projectName != null && f.projectName!.isNotEmpty) {
      where.add('LOWER(project_name) = LOWER(?)');
      args.add(f.projectName);
    }
    if (f.extension != null && f.extension!.isNotEmpty) {
      final normExt = f.extension!.startsWith('.') ? f.extension! : '.${f.extension!}';
      where.add('LOWER(extension) = LOWER(?)');
      args.add(normExt);
    }
    if (f.folderPrefix != null && f.folderPrefix!.isNotEmpty) {
      where.add('LOWER(file_path) LIKE ?');
      args.add('${f.folderPrefix!.toLowerCase()}%');
    }
    if (f.minSizeBytes != null) {
      where.add('size_bytes >= ?');
      args.add(f.minSizeBytes);
    }
    if (f.maxSizeBytes != null) {
      where.add('size_bytes <= ?');
      args.add(f.maxSizeBytes);
    }
    if (f.modifiedRange != null) {
      final now = DateTime.now();
      DateTime? cutoff;
      if (f.modifiedRange == 'today') {
        cutoff = DateTime(now.year, now.month, now.day);
      } else if (f.modifiedRange == '7d') {
        cutoff = now.subtract(const Duration(days: 7));
      } else if (f.modifiedRange == '30d') {
        cutoff = now.subtract(const Duration(days: 30));
      }
      if (cutoff != null) {
        where.add('modified_at >= ?');
        args.add(cutoff.toIso8601String());
      }
    }
  }

  List<String> _cleanQueryTerms(String query) {
    const stop = {'find', 'show', 'where', 'is', 'the', 'all', 'for', 'my', 'me', 'in', 'a', 'an', 'of', 'to', 'files', 'file'};
    return query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9_]+'))
        .where((t) => t.length >= 2 && !stop.contains(t))
        .toList();
  }

  String _buildFtsQuery(String raw, List<String> terms) {
    // Preserve quoted exact phrase if user wrapped query in quotes.
    if (raw.startsWith('"') && raw.endsWith('"') && raw.length > 2) {
      final safe = raw.substring(1, raw.length - 1).replaceAll('"', '');
      return '"$safe"';
    }
    return terms.map((t) => '$t*').join(' OR ');
  }

  Future<void> _saveHistory(String query, String mode, int count) async {
    final db = await _db.database;
    await db.insert('search_history', {
      'query': query,
      'search_mode': mode,
      'result_count': count,
      'created_at': DateTime.now().toIso8601String(),
    });
  }
}
