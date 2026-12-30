import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/database_service.dart';
import '../models/models.dart';
import '../security/credential_store.dart';
import '../tasks/task_manager.dart';
import '../../services/ai_assistant_service.dart';
import '../../services/apk_build_service.dart';
import '../../services/backend_service.dart';
import '../../services/backup_service.dart';
import '../../services/desktop_search_service.dart';
import '../../services/discovery_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/github_service.dart';
import '../../services/process_service.dart';
import '../../services/scheduler_service.dart';
import '../../services/system_monitor_service.dart';
import '../../services/update_manager_service.dart';

final databaseServiceProvider = Provider<DatabaseService>((ref) {
  final svc = DatabaseService();
  ref.onDispose(svc.close);
  return svc;
});

final credentialStoreProvider = Provider<CredentialStore>((ref) {
  return CredentialStore();
});

final taskManagerProvider = Provider<TaskManager>((ref) {
  final mgr = TaskManager();
  ref.onDispose(mgr.dispose);
  return mgr;
});

final processServiceProvider = Provider<ProcessService>((ref) {
  return ProcessService(ref.watch(databaseServiceProvider));
});

final discoveryServiceProvider = Provider<DiscoveryService>((ref) {
  return DiscoveryService(ref.watch(databaseServiceProvider));
});

final backendServiceProvider = Provider<BackendService>((ref) {
  final svc = BackendService(
    ref.watch(databaseServiceProvider),
    ref.watch(processServiceProvider),
  );
  ref.onDispose(svc.dispose);
  return svc;
});

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref.watch(databaseServiceProvider));
});

final apkBuildServiceProvider = Provider<ApkBuildService>((ref) {
  return ApkBuildService(
    ref.watch(databaseServiceProvider),
    ref.watch(processServiceProvider),
  );
});

final githubServiceProvider = Provider<GitHubService>((ref) {
  return GitHubService(
    ref.watch(databaseServiceProvider),
    ref.watch(credentialStoreProvider),
  );
});

final systemMonitorServiceProvider = Provider<SystemMonitorService>((ref) {
  return SystemMonitorService(ref.watch(databaseServiceProvider));
});

final fileManagerServiceProvider = Provider<FileManagerService>((ref) {
  return FileManagerService(ref.watch(databaseServiceProvider));
});

final updateManagerServiceProvider = Provider<UpdateManagerService>((ref) {
  return UpdateManagerService(ref.watch(databaseServiceProvider));
});

final aiAssistantServiceProvider = Provider<AiAssistantService>((ref) {
  return AiAssistantService(
    ref.watch(databaseServiceProvider),
    ref.watch(credentialStoreProvider),
  );
});

final schedulerServiceProvider = Provider<SchedulerService>((ref) {
  return SchedulerService(ref.watch(databaseServiceProvider));
});

final desktopSearchServiceProvider = Provider<DesktopSearchService>((ref) {
  return DesktopSearchService(ref.watch(databaseServiceProvider));
});

final searchIndexStatsProvider = FutureProvider<SearchIndexStats>((ref) async {
  return ref.watch(desktopSearchServiceProvider).getStats();
});

/// Theme mode controller (persisted in SQLite app_settings).
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    _load();
    return ThemeMode.dark;
  }

  Future<void> _load() async {
    final db = ref.read(databaseServiceProvider);
    final val = await db.getSetting('theme_mode');
    if (val == 'light') state = ThemeMode.light;
    if (val == 'dark') state = ThemeMode.dark;
  }

  Future<void> toggle() async {
    final next = state == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    state = next;
    final db = ref.read(databaseServiceProvider);
    await db.setSetting(
      'theme_mode',
      next == ThemeMode.dark ? 'dark' : 'light',
    );
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// Selected sidebar navigation index.
class NavIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void go(int index) => state = index;
}

final navIndexProvider = NotifierProvider<NavIndexNotifier, int>(
  NavIndexNotifier.new,
);

/// Live dashboard KPI statistics from SQLite (real data only).
final dashboardStatsProvider = FutureProvider<DashboardStats>((ref) async {
  final dbSvc = ref.watch(databaseServiceProvider);
  final backend = ref.watch(backendServiceProvider);
  final db = await dbSvc.database;

  int count(List<Map<String, Object?>> r) =>
      r.isEmpty ? 0 : (r.first.values.first as int? ?? 0);

  final totalProjects = count(
    await db.rawQuery('SELECT COUNT(*) FROM projects'),
  );
  final successfulBackups = count(
    await db.rawQuery(
      "SELECT COUNT(*) FROM backups WHERE status = 'completed' AND verified = 1",
    ),
  );
  final githubReleases = count(
    await db.rawQuery('SELECT COUNT(*) FROM github_releases'),
  );
  final pendingUpdates = count(
    await db.rawQuery(
      "SELECT COUNT(*) FROM software_inventory WHERE status = 'update_available'",
    ),
  );
  final scheduledTasks = count(
    await db.rawQuery(
      'SELECT COUNT(*) FROM automation_tasks WHERE enabled = 1',
    ),
  );

  final latestBuildRows = await db.query(
    'build_history',
    where:
        "status = 'completed' AND (build_type = 'release_apk' OR build_type = 'debug_apk')",
    orderBy: 'completed_at DESC',
    limit: 1,
  );
  final latestBuild = latestBuildRows.isEmpty
      ? null
      : '${latestBuildRows.first['project_name']} (${latestBuildRows.first['build_type']})';

  return DashboardStats(
    totalProjects: totalProjects,
    runningServices: backend.runningServices.length,
    successfulBackups: successfulBackups,
    latestApkBuild: latestBuild,
    githubReleases: githubReleases,
    pendingUpdates: pendingUpdates,
    scheduledTasks: scheduledTasks,
  );
});

final projectsListProvider = FutureProvider<List<ProjectRecord>>((ref) async {
  return ref.watch(discoveryServiceProvider).getAllProjects();
});

final backupsListProvider = FutureProvider<List<BackupRecord>>((ref) async {
  return ref.watch(backupServiceProvider).getHistory();
});

final buildsListProvider = FutureProvider<List<BuildRecord>>((ref) async {
  return ref.watch(apkBuildServiceProvider).getBuildHistory();
});

final softwareInventoryProvider = FutureProvider<List<SoftwareToolInfo>>((
  ref,
) async {
  return ref.watch(updateManagerServiceProvider).getInventory();
});

final logsProvider = FutureProvider<List<AutomationLog>>((ref) async {
  final db = await ref.watch(databaseServiceProvider).database;
  final rows = await db.query(
    'automation_logs',
    orderBy: 'id DESC',
    limit: 200,
  );
  return rows.map(AutomationLog.fromMap).toList();
});

final latestSnapshotProvider = FutureProvider<SystemSnapshot>((ref) async {
  return ref.watch(systemMonitorServiceProvider).captureSnapshot();
});
