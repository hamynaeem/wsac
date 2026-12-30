import 'dart:io';

/// Core constants, default paths, safety exclusions, and app metadata for WSAC.
class AppConstants {
  static const String appName = 'Windows Smart Automation Center';
  static const String appShortName = 'WSAC';
  static const String appVersion = '1.0.0';
  static const String appBuildNumber = '1';

  static const String defaultBackupDestination = r'D:\AutomationBackups';

  static const List<String> defaultScanRoots = [
    r'E:\Flutter',
    r'E:\Angular',
  ];

  static const int defaultMaxScanDepth = 3;
  static const int defaultMonitorIntervalSeconds = 5;

  /// Backup directory structure under backup root.
  static const String backupProjectsDir = 'Projects';
  static const String backupDatabasesDir = 'Databases';
  static const String backupConfigurationsDir = 'Configurations';
  static const String backupLogsDir = 'BackupLogs';

  /// Directories always skipped during project discovery and backups.
  static const Set<String> ignoredDirectories = {
    'node_modules',
    'build',
    '.dart_tool',
    'vendor',
    '.git',
    '.angular',
    '.venv',
    'venv',
    '.pytest_cache',
    '__pycache__',
    'dist',
    '.idea',
    '.gradle',
    '.firebase',
    '.vercel',
    'coverage',
    '__MACOSX',
  };

  /// Sensitive filenames and extensions excluded from backups by default.
  static const Set<String> sensitiveFileNames = {
    '.env',
    '.env.local',
    '.env.production',
    '.env.staging',
    '.env.development',
    'key.properties',
    'google-services.json',
    'GoogleService-Info.plist',
    'id_rsa',
    'id_ed25519',
    'credentials.json',
    'service-account.json',
    'secrets.json',
    'secrets.yaml',
  };

  static const Set<String> sensitiveExtensions = {
    '.jks',
    '.keystore',
    '.pem',
    '.key',
    '.p12',
    '.pfx',
    '.ppk',
    '.kdbx',
  };

  /// Windows system directories that must never be scanned, modified, or backed up.
  static List<String> get protectedSystemDirectories {
    final sysDrive = Platform.environment['SystemDrive'] ?? 'C:';
    return [
      '$sysDrive\\Windows',
      '$sysDrive\\Program Files',
      '$sysDrive\\Program Files (x86)',
      '$sysDrive\\ProgramData',
      '$sysDrive\\System Volume Information',
      '$sysDrive\\\$Recycle.Bin',
      '$sysDrive\\Recovery',
    ];
  }

  /// Approved base executable names allowed through the controlled command service.
  static const Set<String> allowedExecutables = {
    'flutter',
    'flutter.bat',
    'dart',
    'dart.bat',
    'node',
    'node.exe',
    'npm',
    'npm.cmd',
    'npx',
    'npx.cmd',
    'ng',
    'ng.cmd',
    'git',
    'git.exe',
    'php',
    'php.exe',
    'composer',
    'composer.bat',
    'python',
    'python.exe',
    'python3',
    'py',
    'java',
    'java.exe',
    'gradlew',
    'gradlew.bat',
    'docker',
    'docker.exe',
    'gh',
    'gh.exe',
    'choco',
    'winget',
    'schtasks',
    'schtasks.exe',
    'code',
    'code.cmd',
    'explorer',
    'explorer.exe',
  };

  /// Default file organization categories for Smart File Manager.
  static const Map<String, Set<String>> fileCategories = {
    'Documents': {
      '.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx',
      '.txt', '.md', '.csv', '.rtf', '.odt', '.ods', '.json', '.xml',
    },
    'Images': {
      '.png', '.jpg', '.jpeg', '.gif', '.bmp', '.webp', '.svg', '.ico', '.tiff',
    },
    'Videos': {
      '.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm',
    },
    'Archives': {
      '.zip', '.rar', '.7z', '.tar', '.gz', '.bz2', '.xz',
    },
    'Installers': {
      '.exe', '.msi', '.msix', '.appx', '.dmg', '.pkg', '.deb', '.apk', '.aab',
    },
  };
}
