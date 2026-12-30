import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wsac/core/database/database_service.dart';
import 'package:wsac/services/desktop_search_service.dart';

void main() {
  late Directory tempDir;
  late DatabaseService dbSvc;
  late DesktopSearchService searchSvc;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('wsac_search_test_');
    dbSvc = DatabaseService();
    await dbSvc.openDatabaseWithPath(p.join(tempDir.path, 'wsac_test.db'));
    searchSvc = DesktopSearchService(dbSvc);
  });

  tearDown(() async {
    await dbSvc.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('v2 migration creates all 8 AI Desktop Search tables including FTS5', () async {
    final db = await dbSvc.database;
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
    );
    final tables = rows.map((r) => r['name'] as String).toSet();
    expect(
      tables.containsAll({
        'indexed_files',
        'indexed_chunks',
        'search_index',
        'search_history',
        'search_favorites',
        'search_exclusions',
        'embedding_metadata',
        'indexing_jobs',
      }),
      isTrue,
    );
  });

  test('incremental indexing, exclusions, FTS5, semantic, and duplicates work end-to-end', () async {
    final docsRoot = Directory(p.join(tempDir.path, 'projects'))..createSync();
    final dartFile = File(p.join(docsRoot.path, 'payment_service.dart'))
      ..writeAsStringSync(
        'class AppointmentPaymentService { Future<void> processStripePayment() async {} }',
      );
    final dupFile = File(p.join(docsRoot.path, 'payment_service_copy.dart'))
      ..writeAsStringSync(
        'class AppointmentPaymentService { Future<void> processStripePayment() async {} }',
      );
    final phpFile = File(p.join(docsRoot.path, 'database.php'))
      ..writeAsStringSync(
        '<?php return ["default" => "mysql", "host" => "127.0.0.1"];',
      );
    // Sensitive file must be excluded!
    File(p.join(docsRoot.path, '.env')).writeAsStringSync('API_KEY=topsecret123');

    // First index run
    final first = await searchSvc.indexRoots(explicitRoots: [docsRoot.path]);
    expect(first['indexed'], 3);

    // Second index run must skip unchanged files (SHA-256)
    final second = await searchSvc.indexRoots(explicitRoots: [docsRoot.path]);
    expect(second['indexed'], 0);
    expect(second['skipped'], greaterThanOrEqualTo(4));

    // Exact filename search
    final exact = await searchSvc.search(
      'database.php',
      filters: const SearchFilters(exactFilename: true, mode: 'exact'),
    );
    expect(exact.length, 1);
    expect(exact.first.fileName, 'database.php');

    // FTS5 content search
    final fts = await searchSvc.search(
      '"AppointmentPaymentService"',
      filters: const SearchFilters(mode: 'fts5'),
    );
    expect(fts.length, 2);

    // Semantic similarity search (offline)
    final sem = await searchSvc.search(
      'appointment payment stripe',
      filters: const SearchFilters(mode: 'semantic'),
    );
    expect(sem, isNotEmpty);

    // Excluded .env must never appear in results
    final envHits = await searchSvc.search('topsecret123');
    expect(envHits, isEmpty);

    // Extension filter
    final phpOnly = await searchSvc.search(
      'mysql',
      filters: const SearchFilters(extension: '.php'),
    );
    expect(phpOnly.length, 1);
    expect(phpOnly.first.filePath, phpFile.path);

    // Duplicate detection via SHA-256
    final dupes = await searchSvc.findIndexedDuplicates();
    expect(dupes.length, 1);
    expect(dupes.first.paths, containsAll([dartFile.path, dupFile.path]));

    // Safe read-only preview
    final prev = await searchSvc.previewFile(dartFile.path);
    expect(prev.isText, isTrue);
    expect(prev.content, contains('AppointmentPaymentService'));

    // Grounded AI assistant returns real path
    final answer = await searchSvc.askSearchAssistant('stripe payment');
    expect(answer, contains('payment_service.dart'));

    // History & favorites
    final hist = await searchSvc.getHistory();
    expect(hist, isNotEmpty);
    await searchSvc.addFavorite(label: 'Payment', filePath: dartFile.path);
    final favs = await searchSvc.getFavorites();
    expect(favs.length, 1);

    // Delete file and verify cleanup on re-index
    dupFile.deleteSync();
    final third = await searchSvc.indexRoots(explicitRoots: [docsRoot.path]);
    expect(third['deleted'], 1);
  });

  test('local embedding cosine similarity matches related text higher than unrelated', () {
    final vQuery = DesktopSearchService.computeLocalEmbedding('laravel database config');
    final vGood = DesktopSearchService.computeLocalEmbedding('laravel mysql database connection config');
    final vBad = DesktopSearchService.computeLocalEmbedding('flutter animation widget gradient');
    expect(
      DesktopSearchService.cosineSimilarity(vQuery, vGood),
      greaterThan(DesktopSearchService.cosineSimilarity(vQuery, vBad)),
    );
  });
}
