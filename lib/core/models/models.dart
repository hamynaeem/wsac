import 'dart:convert';

class ProjectRecord {
  final int? id;
  final String name;
  final String path;
  final String? parentPath;
  final String technology;
  final String? frameworkVersion;
  final String? gitBranch;
  final String? gitRemote;
  final bool hasGit;
  final double confidence;
  final List<String> evidence;
  final String backendStatus;
  final bool manualOverride;
  final DateTime lastScanAt;

  const ProjectRecord({
    this.id,
    required this.name,
    required this.path,
    this.parentPath,
    required this.technology,
    this.frameworkVersion,
    this.gitBranch,
    this.gitRemote,
    this.hasGit = false,
    this.confidence = 0.0,
    this.evidence = const [],
    this.backendStatus = 'stopped',
    this.manualOverride = false,
    required this.lastScanAt,
  });

  factory ProjectRecord.fromMap(Map<String, Object?> map) {
    List<String> parsedEvidence = const [];
    final raw = map['evidence'] as String?;
    if (raw != null && raw.isNotEmpty) {
      try {
        parsedEvidence = (jsonDecode(raw) as List).cast<String>();
      } catch (_) {}
    }
    return ProjectRecord(
      id: map['id'] as int?,
      name: map['name'] as String,
      path: map['path'] as String,
      parentPath: map['parent_path'] as String?,
      technology: map['technology'] as String,
      frameworkVersion: map['framework_version'] as String?,
      gitBranch: map['git_branch'] as String?,
      gitRemote: map['git_remote'] as String?,
      hasGit: (map['has_git'] as int? ?? 0) == 1,
      confidence: (map['confidence'] as num? ?? 0).toDouble(),
      evidence: parsedEvidence,
      backendStatus: map['backend_status'] as String? ?? 'stopped',
      manualOverride: (map['manual_override'] as int? ?? 0) == 1,
      lastScanAt: DateTime.tryParse(map['last_scan_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, Object?> toMap() {
    final now = DateTime.now().toIso8601String();
    return {
      if (id != null) 'id': id,
      'name': name,
      'path': path,
      'parent_path': parentPath,
      'technology': technology,
      'framework_version': frameworkVersion,
      'git_branch': gitBranch,
      'git_remote': gitRemote,
      'has_git': hasGit ? 1 : 0,
      'confidence': confidence,
      'evidence': jsonEncode(evidence),
      'backend_status': backendStatus,
      'manual_override': manualOverride ? 1 : 0,
      'last_scan_at': lastScanAt.toIso8601String(),
      'created_at': now,
      'updated_at': now,
    };
  }
}

class ProjectCommand {
  final int? id;
  final int projectId;
  final String label;
  final String command;
  final String workingDir;
  final String category;
  final bool approved;
  final String source;

  const ProjectCommand({
    this.id,
    required this.projectId,
    required this.label,
    required this.command,
    required this.workingDir,
    this.category = 'general',
    this.approved = false,
    this.source = 'detected',
  });

  factory ProjectCommand.fromMap(Map<String, Object?> map) => ProjectCommand(
        id: map['id'] as int?,
        projectId: map['project_id'] as int,
        label: map['label'] as String,
        command: map['command'] as String,
        workingDir: map['working_dir'] as String,
        category: map['category'] as String? ?? 'general',
        approved: (map['approved'] as int? ?? 0) == 1,
        source: map['source'] as String? ?? 'detected',
      );
}

class BackupRecord {
  final int? id;
  final int? projectId;
  final String projectName;
  final String sourcePath;
  final String archivePath;
  final String backupType;
  final String status;
  final int fileCount;
  final int sizeBytes;
  final String? sha256;
  final bool verified;
  final String? errorMessage;
  final DateTime startedAt;
  final DateTime? completedAt;

  const BackupRecord({
    this.id,
    this.projectId,
    required this.projectName,
    required this.sourcePath,
    required this.archivePath,
    required this.backupType,
    required this.status,
    this.fileCount = 0,
    this.sizeBytes = 0,
    this.sha256,
    this.verified = false,
    this.errorMessage,
    required this.startedAt,
    this.completedAt,
  });

  factory BackupRecord.fromMap(Map<String, Object?> map) => BackupRecord(
        id: map['id'] as int?,
        projectId: map['project_id'] as int?,
        projectName: map['project_name'] as String,
        sourcePath: map['source_path'] as String,
        archivePath: map['archive_path'] as String,
        backupType: map['backup_type'] as String,
        status: map['status'] as String,
        fileCount: map['file_count'] as int? ?? 0,
        sizeBytes: map['size_bytes'] as int? ?? 0,
        sha256: map['sha256'] as String?,
        verified: (map['verified'] as int? ?? 0) == 1,
        errorMessage: map['error_message'] as String?,
        startedAt: DateTime.tryParse(map['started_at'] as String? ?? '') ??
            DateTime.now(),
        completedAt: DateTime.tryParse(map['completed_at'] as String? ?? ''),
      );
}

class BuildRecord {
  final int? id;
  final int projectId;
  final String projectName;
  final String buildType;
  final String? version;
  final String? buildNumber;
  final String? artifactPath;
  final int? artifactSizeBytes;
  final bool isSigned;
  final String status;
  final String? outputLog;
  final String? errorMessage;
  final DateTime startedAt;
  final DateTime? completedAt;

  const BuildRecord({
    this.id,
    required this.projectId,
    required this.projectName,
    required this.buildType,
    this.version,
    this.buildNumber,
    this.artifactPath,
    this.artifactSizeBytes,
    this.isSigned = false,
    required this.status,
    this.outputLog,
    this.errorMessage,
    required this.startedAt,
    this.completedAt,
  });

  factory BuildRecord.fromMap(Map<String, Object?> map) => BuildRecord(
        id: map['id'] as int?,
        projectId: map['project_id'] as int,
        projectName: map['project_name'] as String,
        buildType: map['build_type'] as String,
        version: map['version'] as String?,
        buildNumber: map['build_number'] as String?,
        artifactPath: map['artifact_path'] as String?,
        artifactSizeBytes: map['artifact_size_bytes'] as int?,
        isSigned: (map['is_signed'] as int? ?? 0) == 1,
        status: map['status'] as String,
        outputLog: map['output_log'] as String?,
        errorMessage: map['error_message'] as String?,
        startedAt: DateTime.tryParse(map['started_at'] as String? ?? '') ??
            DateTime.now(),
        completedAt: DateTime.tryParse(map['completed_at'] as String? ?? ''),
      );
}

class DiskInfo {
  final String drive;
  final double totalGb;
  final double freeGb;
  final double usedPercent;

  const DiskInfo({
    required this.drive,
    required this.totalGb,
    required this.freeGb,
    required this.usedPercent,
  });

  Map<String, dynamic> toJson() => {
        'drive': drive,
        'totalGb': totalGb,
        'freeGb': freeGb,
        'usedPercent': usedPercent,
      };

  factory DiskInfo.fromJson(Map<String, dynamic> json) => DiskInfo(
        drive: json['drive'] as String? ?? '',
        totalGb: (json['totalGb'] as num? ?? 0).toDouble(),
        freeGb: (json['freeGb'] as num? ?? 0).toDouble(),
        usedPercent: (json['usedPercent'] as num? ?? 0).toDouble(),
      );
}

class SystemSnapshot {
  final double cpuPercent;
  final double ramPercent;
  final double ramTotalMb;
  final double ramAvailableMb;
  final List<DiskInfo> disks;
  final int? batteryPercent;
  final bool? isCharging;
  final bool networkConnected;
  final int uptimeSeconds;
  final DateTime recordedAt;

  const SystemSnapshot({
    required this.cpuPercent,
    required this.ramPercent,
    required this.ramTotalMb,
    required this.ramAvailableMb,
    required this.disks,
    this.batteryPercent,
    this.isCharging,
    this.networkConnected = true,
    this.uptimeSeconds = 0,
    required this.recordedAt,
  });
}

class SoftwareToolInfo {
  final String toolName;
  final String? installedVersion;
  final String? availableVersion;
  final String? executablePath;
  final String status;
  final String? compatibilityNote;
  final DateTime lastCheckedAt;

  const SoftwareToolInfo({
    required this.toolName,
    this.installedVersion,
    this.availableVersion,
    this.executablePath,
    required this.status,
    this.compatibilityNote,
    required this.lastCheckedAt,
  });

  factory SoftwareToolInfo.fromMap(Map<String, Object?> map) =>
      SoftwareToolInfo(
        toolName: map['tool_name'] as String,
        installedVersion: map['installed_version'] as String?,
        availableVersion: map['available_version'] as String?,
        executablePath: map['executable_path'] as String?,
        status: map['status'] as String? ?? 'unknown',
        compatibilityNote: map['compatibility_note'] as String?,
        lastCheckedAt:
            DateTime.tryParse(map['last_checked_at'] as String? ?? '') ??
                DateTime.now(),
      );
}

class AutomationLog {
  final int id;
  final String module;
  final String level;
  final String message;
  final String? details;
  final int? projectId;
  final DateTime createdAt;

  const AutomationLog({
    required this.id,
    required this.module,
    required this.level,
    required this.message,
    this.details,
    this.projectId,
    required this.createdAt,
  });

  factory AutomationLog.fromMap(Map<String, Object?> map) => AutomationLog(
        id: map['id'] as int,
        module: map['module'] as String,
        level: map['level'] as String,
        message: map['message'] as String,
        details: map['details'] as String?,
        projectId: map['project_id'] as int?,
        createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
            DateTime.now(),
      );
}

class DashboardStats {
  final int totalProjects;
  final int runningServices;
  final int successfulBackups;
  final String? latestApkBuild;
  final int githubReleases;
  final int pendingUpdates;
  final int scheduledTasks;

  const DashboardStats({
    this.totalProjects = 0,
    this.runningServices = 0,
    this.successfulBackups = 0,
    this.latestApkBuild,
    this.githubReleases = 0,
    this.pendingUpdates = 0,
    this.scheduledTasks = 0,
  });
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
