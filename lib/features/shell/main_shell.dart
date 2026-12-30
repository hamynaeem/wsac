import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../core/providers/app_providers.dart';
import '../ai_assistant/ai_assistant_screen.dart';
import '../apk_builder/apk_builder_screen.dart';
import '../backend/backend_launcher_screen.dart';
import '../backups/backups_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../desktop_search/desktop_search_screen.dart';
import '../file_manager/file_manager_screen.dart';
import '../github/github_screen.dart';
import '../logs/logs_screen.dart';
import '../projects/projects_screen.dart';
import '../scheduler/scheduler_screen.dart';
import '../settings/settings_screen.dart';
import '../system_monitor/system_monitor_screen.dart';
import '../updates/updates_screen.dart';

class _NavItem {
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  const _NavItem(this.label, this.icon, this.selectedIcon);
}

const List<_NavItem> _navItems = [
  _NavItem('Dashboard', Icons.dashboard_outlined, Icons.dashboard),
  _NavItem('AI Desktop Search', Icons.manage_search_outlined, Icons.manage_search),
  _NavItem('Projects', Icons.folder_copy_outlined, Icons.folder_copy),
  _NavItem('Backend Launcher', Icons.play_circle_outline, Icons.play_circle),
  _NavItem('Backups', Icons.backup_outlined, Icons.backup),
  _NavItem('APK Builder', Icons.android_outlined, Icons.android),
  _NavItem('GitHub', Icons.source_outlined, Icons.source),
  _NavItem('System Monitor', Icons.monitor_heart_outlined, Icons.monitor_heart),
  _NavItem('AI Assistant', Icons.auto_awesome_outlined, Icons.auto_awesome),
  _NavItem('Software Updates', Icons.system_update_outlined, Icons.system_update),
  _NavItem('File Manager', Icons.drive_file_move_outlined, Icons.drive_file_move),
  _NavItem('Scheduler', Icons.schedule_outlined, Icons.schedule),
  _NavItem('Logs', Icons.receipt_long_outlined, Icons.receipt_long),
  _NavItem('Settings', Icons.settings_outlined, Icons.settings),
];

class _OpenQuickSearchIntent extends Intent {
  const _OpenQuickSearchIntent();
}

class MainShell extends ConsumerWidget {
  const MainShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(navIndexProvider);
    final themeMode = ref.watch(themeModeProvider);
    final scheme = Theme.of(context).colorScheme;

    final screens = const [
      DashboardScreen(),
      DesktopSearchScreen(),
      ProjectsScreen(),
      BackendLauncherScreen(),
      BackupsScreen(),
      ApkBuilderScreen(),
      GitHubScreen(),
      SystemMonitorScreen(),
      AiAssistantScreen(),
      UpdatesScreen(),
      FileManagerScreen(),
      SchedulerScreen(),
      LogsScreen(),
      SettingsScreen(),
    ];

    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space, control: true, shift: true):
            _OpenQuickSearchIntent(),
      },
      child: Actions(
        actions: {
          _OpenQuickSearchIntent: CallbackAction<_OpenQuickSearchIntent>(
            onInvoke: (_) {
              showDialog(
                context: context,
                builder: (_) => const QuickDesktopSearchDialog(),
              );
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
      body: Row(
        children: [
          Container(
            width: 236,
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              border: Border(
                right: BorderSide(
                  color: Theme.of(context).dividerTheme.color ?? Colors.grey,
                ),
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.bolt_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppConstants.appShortName,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              'v${AppConstants.appVersion}',
                              style: TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    itemCount: _navItems.length,
                    itemBuilder: (context, i) {
                      final item = _navItems[i];
                      final selected = i == index;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1.5),
                        child: Material(
                          color: selected
                              ? scheme.primary.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => ref.read(navIndexProvider.notifier).go(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    selected ? item.selectedIcon : item.icon,
                                    size: 19,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: selected
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: selected
                                            ? scheme.primary
                                            : scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Toggle Light/Dark Mode',
                        icon: Icon(
                          themeMode == ThemeMode.dark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                          size: 19,
                        ),
                        onPressed: () =>
                            ref.read(themeModeProvider.notifier).toggle(),
                      ),
                      const Expanded(
                        child: Text(
                          'Local Secure Mode',
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardTheme.color,
                    border: Border(
                      bottom: BorderSide(
                        color: Theme.of(context).dividerTheme.color ?? Colors.grey,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        _navItems[index].label,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      OutlinedButton.icon(
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (_) => const QuickDesktopSearchDialog(),
                          );
                        },
                        icon: const Icon(Icons.search, size: 16),
                        label: const Text('Quick Search (Ctrl+Shift+Space)',
                            style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Refresh Dashboard Stats',
                        icon: const Icon(Icons.refresh, size: 19),
                        onPressed: () {
                          ref.invalidate(dashboardStatsProvider);
                          ref.invalidate(searchIndexStatsProvider);
                          ref.invalidate(projectsListProvider);
                          ref.invalidate(backupsListProvider);
                          ref.invalidate(buildsListProvider);
                          ref.invalidate(logsProvider);
                        },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: index,
                    children: screens,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
        ),
      ),
    );
  }
}
