import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Versioned SQLite migrations implementing all 17 required WSAC tables,
/// foreign keys, indexes, status fields, and timestamps.
class DatabaseMigrations {
  static const int currentVersion = 2;

  static Future<void> run(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 1) {
      await _v1(db);
    }
    if (oldVersion < 2) {
      await _v2DesktopSearch(db);
    }
  }

  static Future<void> _v1(Database db) async {
    final batch = db.batch();

    batch.execute('''
      CREATE TABLE IF NOT EXISTS projects (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        path TEXT NOT NULL UNIQUE,
        parent_path TEXT,
        technology TEXT NOT NULL,
        framework_version TEXT,
        git_branch TEXT,
        git_remote TEXT,
        has_git INTEGER NOT NULL DEFAULT 0,
        confidence REAL NOT NULL DEFAULT 0.0,
        evidence TEXT NOT NULL DEFAULT '[]',
        backend_status TEXT NOT NULL DEFAULT 'stopped',
        manual_override INTEGER NOT NULL DEFAULT 0,
        last_scan_at TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_projects_tech ON projects(technology);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_projects_parent ON projects(parent_path);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS project_commands (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL,
        label TEXT NOT NULL,
        command TEXT NOT NULL,
        working_dir TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'general',
        approved INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL DEFAULT 'detected',
        created_at TEXT NOT NULL,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_cmd_project ON project_commands(project_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS project_services (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL,
        command_id INTEGER,
        name TEXT NOT NULL,
        pid INTEGER,
        port INTEGER,
        status TEXT NOT NULL DEFAULT 'stopped',
        health_url TEXT,
        started_at TEXT,
        stopped_at TEXT,
        last_error TEXT,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE,
        FOREIGN KEY (command_id) REFERENCES project_commands(id) ON DELETE SET NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_svc_status ON project_services(status);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS backup_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER,
        name TEXT NOT NULL,
        source_path TEXT NOT NULL,
        destination_root TEXT NOT NULL,
        backup_type TEXT NOT NULL DEFAULT 'full',
        include_encrypted_config INTEGER NOT NULL DEFAULT 0,
        retention_count INTEGER NOT NULL DEFAULT 5,
        schedule_cron TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE SET NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS backups (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        job_id INTEGER,
        project_id INTEGER,
        project_name TEXT NOT NULL,
        source_path TEXT NOT NULL,
        archive_path TEXT NOT NULL,
        backup_type TEXT NOT NULL,
        status TEXT NOT NULL,
        file_count INTEGER NOT NULL DEFAULT 0,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        sha256 TEXT,
        verified INTEGER NOT NULL DEFAULT 0,
        error_message TEXT,
        started_at TEXT NOT NULL,
        completed_at TEXT,
        FOREIGN KEY (job_id) REFERENCES backup_jobs(id) ON DELETE SET NULL,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE SET NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_backups_status ON backups(status);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_backups_project ON backups(project_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS backup_files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        backup_id INTEGER NOT NULL,
        relative_path TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        sha256 TEXT NOT NULL,
        modified_at TEXT NOT NULL,
        FOREIGN KEY (backup_id) REFERENCES backups(id) ON DELETE CASCADE
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_backup_files_bid ON backup_files(backup_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS build_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL,
        project_name TEXT NOT NULL,
        build_type TEXT NOT NULL,
        version TEXT,
        build_number TEXT,
        artifact_path TEXT,
        artifact_size_bytes INTEGER,
        is_signed INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        output_log TEXT,
        error_message TEXT,
        started_at TEXT NOT NULL,
        completed_at TEXT,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_builds_project ON build_history(project_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS github_repositories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL UNIQUE,
        owner TEXT NOT NULL,
        repo TEXT NOT NULL,
        remote_url TEXT NOT NULL,
        default_branch TEXT,
        last_synced_at TEXT,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS github_releases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL,
        tag_name TEXT NOT NULL,
        title TEXT NOT NULL,
        release_notes TEXT,
        artifact_path TEXT,
        download_url TEXT,
        html_url TEXT,
        status TEXT NOT NULL,
        error_message TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS system_snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        cpu_percent REAL NOT NULL,
        ram_percent REAL NOT NULL,
        ram_total_mb REAL NOT NULL,
        ram_available_mb REAL NOT NULL,
        disk_json TEXT NOT NULL,
        battery_percent INTEGER,
        is_charging INTEGER,
        network_connected INTEGER NOT NULL DEFAULT 1,
        uptime_seconds INTEGER NOT NULL DEFAULT 0,
        recorded_at TEXT NOT NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_sys_recorded ON system_snapshots(recorded_at);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS software_inventory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        tool_name TEXT NOT NULL UNIQUE,
        installed_version TEXT,
        available_version TEXT,
        executable_path TEXT,
        status TEXT NOT NULL DEFAULT 'unknown',
        compatibility_note TEXT,
        last_checked_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS update_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        tool_name TEXT NOT NULL,
        from_version TEXT,
        to_version TEXT,
        method TEXT NOT NULL,
        status TEXT NOT NULL,
        log_output TEXT,
        error_message TEXT,
        executed_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS automation_tasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        task_type TEXT NOT NULL,
        schedule TEXT NOT NULL,
        target_id INTEGER,
        windows_task_name TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        last_run_at TEXT,
        next_run_at TEXT,
        last_status TEXT NOT NULL DEFAULT 'idle',
        last_error TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS automation_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        module TEXT NOT NULL,
        level TEXT NOT NULL,
        message TEXT NOT NULL,
        details TEXT,
        project_id INTEGER,
        created_at TEXT NOT NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_logs_module ON automation_logs(module);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_logs_created ON automation_logs(created_at);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS file_operations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_id TEXT NOT NULL,
        operation_type TEXT NOT NULL,
        source_path TEXT NOT NULL,
        destination_path TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        sha256 TEXT,
        status TEXT NOT NULL,
        undone INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_file_ops_batch ON file_operations(batch_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS ai_conversations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        proposed_action_json TEXT,
        approved INTEGER,
        provider TEXT NOT NULL DEFAULT 'local',
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await batch.commit(noResult: true);
  }

  /// Version 2: AI Desktop Search tables + SQLite FTS5 virtual table.
  /// Preserves all v1 tables without modification.
  static Future<void> _v2DesktopSearch(Database db) async {
    final batch = db.batch();

    batch.execute('''
      CREATE TABLE IF NOT EXISTS indexed_files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_path TEXT NOT NULL UNIQUE,
        file_name TEXT NOT NULL,
        extension TEXT NOT NULL,
        folder_path TEXT NOT NULL,
        project_id INTEGER,
        project_name TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        modified_at TEXT NOT NULL,
        sha256 TEXT,
        is_binary INTEGER NOT NULL DEFAULT 0,
        ocr_status TEXT NOT NULL DEFAULT 'not_applicable',
        index_status TEXT NOT NULL DEFAULT 'indexed',
        error_message TEXT,
        indexed_at TEXT NOT NULL,
        FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE SET NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_if_ext ON indexed_files(extension);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_if_project ON indexed_files(project_id);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_if_sha256 ON indexed_files(sha256);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_if_modified ON indexed_files(modified_at);');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_if_name ON indexed_files(file_name);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS indexed_chunks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_id INTEGER NOT NULL,
        chunk_index INTEGER NOT NULL,
        content TEXT NOT NULL,
        token_count INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        UNIQUE(file_id, chunk_index),
        FOREIGN KEY (file_id) REFERENCES indexed_files(id) ON DELETE CASCADE
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_chunks_file ON indexed_chunks(file_id);');

    batch.execute('''
      CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(
        file_id UNINDEXED,
        file_name,
        file_path,
        project_name,
        content,
        tokenize='porter unicode61'
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS embedding_metadata (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        chunk_id INTEGER NOT NULL UNIQUE,
        file_id INTEGER NOT NULL,
        model_name TEXT NOT NULL,
        vector_json TEXT NOT NULL,
        dimensions INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (chunk_id) REFERENCES indexed_chunks(id) ON DELETE CASCADE,
        FOREIGN KEY (file_id) REFERENCES indexed_files(id) ON DELETE CASCADE
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_emb_file ON embedding_metadata(file_id);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS search_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        query TEXT NOT NULL,
        search_mode TEXT NOT NULL DEFAULT 'hybrid',
        filters_json TEXT,
        result_count INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');
    batch.execute('CREATE INDEX IF NOT EXISTS idx_sh_created ON search_history(created_at);');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS search_favorites (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        label TEXT NOT NULL,
        query TEXT,
        file_path TEXT,
        favorite_type TEXT NOT NULL DEFAULT 'file',
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS search_exclusions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        pattern TEXT NOT NULL UNIQUE,
        exclusion_type TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        is_default INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS indexing_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        root_path TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        total_scanned INTEGER NOT NULL DEFAULT 0,
        indexed_count INTEGER NOT NULL DEFAULT 0,
        skipped_count INTEGER NOT NULL DEFAULT 0,
        deleted_count INTEGER NOT NULL DEFAULT 0,
        error_count INTEGER NOT NULL DEFAULT 0,
        error_message TEXT,
        started_at TEXT NOT NULL,
        completed_at TEXT
      );
    ''');

    final now = DateTime.now().toIso8601String();
    final defaultExclusions = [
      ('.env', 'filename'),
      ('.env.local', 'filename'),
      ('.env.production', 'filename'),
      ('credentials.json', 'filename'),
      ('service-account.json', 'filename'),
      ('id_rsa', 'filename'),
      ('id_ed25519', 'filename'),
      ('.git-credentials', 'filename'),
      ('.key', 'extension'),
      ('.pem', 'extension'),
      ('.jks', 'extension'),
      ('.keystore', 'extension'),
      ('.p12', 'extension'),
      ('.pfx', 'extension'),
      ('.ppk', 'extension'),
      ('.kdbx', 'extension'),
      ('node_modules', 'folder'),
      ('.dart_tool', 'folder'),
      ('vendor', 'folder'),
      ('.git', 'folder'),
      ('__pycache__', 'folder'),
      ('.venv', 'folder'),
      ('venv', 'folder'),
    ];
    for (final (pat, type) in defaultExclusions) {
      batch.execute(
        '''
        INSERT OR IGNORE INTO search_exclusions (pattern, exclusion_type, enabled, is_default, created_at)
        VALUES (?, ?, 1, 1, ?)
        ''',
        [pat, type, now],
      );
    }

    await batch.commit(noResult: true);
  }
}
