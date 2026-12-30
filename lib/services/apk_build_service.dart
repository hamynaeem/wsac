import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import '../core/database/database_service.dart';
import '../core/models/models.dart';
import 'process_service.dart';

class AndroidEnvironmentCheck {
  final bool flutterAvailable;
  final String? flutterVersion;
  final bool androidSdkAvailable;
  final String? androidSdkPath;
  final bool javaAvailable;
  final String? javaHome;
  final bool envVarsConfigured;

  const AndroidEnvironmentCheck({
    required this.flutterAvailable,
    this.flutterVersion,
    required this.androidSdkAvailable,
    this.androidSdkPath,
    required this.javaAvailable,
    this.javaHome,
    required this.envVarsConfigured,
  });
}

class SigningCheck {
  final bool hasKeyProperties;
  final bool hasReleaseSigningConfig;
  final String summary;

  const SigningCheck({
    required this.hasKeyProperties,
    required this.hasReleaseSigningConfig,
    required this.summary,
  });
}

/// Manages Flutter Android environment checks, signing safety verification
/// (never exposing passwords), analyze/test runs, APK/AAB builds, and history.
class ApkBuildService {
  final DatabaseService _db;
  final ProcessService _process;

  ApkBuildService(this._db, this._process);

  Future<List<BuildRecord>> getBuildHistory() async {
    final db = await _db.database;
    final rows =
        await db.query('build_history', orderBy: 'started_at DESC', limit: 100);
    return rows.map(BuildRecord.fromMap).toList();
  }

  Future<AndroidEnvironmentCheck> checkEnvironment() async {
    final flutterRes = await Process.run('where', ['flutter']).catchError(
      (_) => ProcessResult(0, 1, '', ''),
    );
    final flutterOk = flutterRes.exitCode == 0;

    String? sdkPath = Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'];
    final envOk = sdkPath != null && sdkPath.isNotEmpty;
    if (!envOk) {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (localAppData != null) {
        final fallback = p.join(localAppData, 'Android', 'Sdk');
        if (await Directory(fallback).exists()) {
          sdkPath = fallback;
        }
      }
    }
    final sdkOk = sdkPath != null && await Directory(sdkPath).exists();

    final javaHome = Platform.environment['JAVA_HOME'];
    final javaRes = await Process.run('where', ['java']).catchError(
      (_) => ProcessResult(0, 1, '', ''),
    );

    return AndroidEnvironmentCheck(
      flutterAvailable: flutterOk,
      androidSdkAvailable: sdkOk,
      androidSdkPath: sdkPath,
      javaAvailable: javaRes.exitCode == 0,
      javaHome: javaHome,
      envVarsConfigured: envOk,
    );
  }

  /// Inspects signing configuration WITHOUT reading or displaying any passwords.
  Future<SigningCheck> inspectSigning(String projectPath) async {
    final keyProps = File(p.join(projectPath, 'android', 'key.properties'));
    final hasKeyProps = await keyProps.exists();
    bool hasReleaseBlock = false;

    for (final gradleName in ['build.gradle.kts', 'build.gradle']) {
      final gradleFile = File(p.join(projectPath, 'android', 'app', gradleName));
      if (await gradleFile.exists()) {
        final text = await gradleFile.readAsString();
        if (text.contains('signingConfigs') && text.contains('release')) {
          hasReleaseBlock = true;
        }
        break;
      }
    }

    if (hasKeyProps && hasReleaseBlock) {
      return const SigningCheck(
        hasKeyProperties: true,
        hasReleaseSigningConfig: true,
        summary: 'Release signing configuration detected (secrets not displayed).',
      );
    }
    if (!hasKeyProps) {
      return SigningCheck(
        hasKeyProperties: false,
        hasReleaseSigningConfig: hasReleaseBlock,
        summary: 'Warning: android/key.properties not found. Build may be unsigned or debug-signed.',
      );
    }
    return const SigningCheck(
      hasKeyProperties: true,
      hasReleaseSigningConfig: false,
      summary: 'key.properties found, but release signingConfigs block was not detected.',
    );
  }

  Future<(String? version, String? buildNumber)> readPubspecVersion(
    String projectPath,
  ) async {
    try {
      final f = File(p.join(projectPath, 'pubspec.yaml'));
      if (!await f.exists()) return (null, null);
      final doc = loadYaml(await f.readAsString());
      if (doc is YamlMap && doc['version'] != null) {
        final raw = doc['version'].toString();
        final parts = raw.split('+');
        return (parts.first, parts.length > 1 ? parts[1] : null);
      }
    } catch (_) {}
    return (null, null);
  }

  Future<BuildRecord> runBuild({
    required ProjectRecord project,
    required String buildType, // 'analyze', 'test', 'debug_apk', 'release_apk', 'release_aab'
  }) async {
    final startedAt = DateTime.now();
    final (version, buildNumber) = await readPubspecVersion(project.path);
    final signing = await inspectSigning(project.path);
    final isSigned = buildType.startsWith('release') &&
        signing.hasKeyProperties &&
        signing.hasReleaseSigningConfig;

    final args = switch (buildType) {
      'analyze' => ['analyze'],
      'test' => ['test'],
      'debug_apk' => ['build', 'apk', '--debug'],
      'release_apk' => ['build', 'apk', '--release'],
      'release_aab' => ['build', 'appbundle', '--release'],
      _ => throw ArgumentError('Unsupported build type: $buildType'),
    };

    final db = await _db.database;
    final id = await db.insert('build_history', {
      'project_id': project.id!,
      'project_name': project.name,
      'build_type': buildType,
      'version': version,
      'build_number': buildNumber,
      'is_signed': isSigned ? 1 : 0,
      'status': 'running',
      'started_at': startedAt.toIso8601String(),
    });

    try {
      final res = await _process.runAllowed(
        executable: 'flutter',
        arguments: args,
        workingDirectory: project.path,
        timeout: const Duration(minutes: 15),
        module: 'apk_builder',
        projectId: project.id,
      );

      String? artifactPath;
      int? artifactSize;
      if (res.isSuccess) {
        final relArtifact = switch (buildType) {
          'debug_apk' => p.join('build', 'app', 'outputs', 'flutter-apk', 'app-debug.apk'),
          'release_apk' => p.join('build', 'app', 'outputs', 'flutter-apk', 'app-release.apk'),
          'release_aab' => p.join('build', 'app', 'outputs', 'bundle', 'release', 'app-release.aab'),
          _ => null,
        };
        if (relArtifact != null) {
          final f = File(p.join(project.path, relArtifact));
          if (await f.exists() && await f.length() > 0) {
            artifactPath = f.path;
            artifactSize = await f.length();
          }
        }
      }

      final completedAt = DateTime.now();
      final combinedLog = '${res.stdout}\n${res.stderr}'.trim();
      final status = res.isSuccess ? 'completed' : 'failed';

      await db.update(
        'build_history',
        {
          'artifact_path': artifactPath,
          'artifact_size_bytes': artifactSize,
          'status': status,
          'output_log': combinedLog,
          if (!res.isSuccess)
            'error_message': res.timedOut ? 'Build timed out' : 'Exit code ${res.exitCode}',
          'completed_at': completedAt.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      return BuildRecord(
        id: id,
        projectId: project.id!,
        projectName: project.name,
        buildType: buildType,
        version: version,
        buildNumber: buildNumber,
        artifactPath: artifactPath,
        artifactSizeBytes: artifactSize,
        isSigned: isSigned,
        status: status,
        outputLog: combinedLog,
        errorMessage: res.isSuccess ? null : 'Exit code ${res.exitCode}',
        startedAt: startedAt,
        completedAt: completedAt,
      );
    } catch (e) {
      await db.update(
        'build_history',
        {
          'status': 'failed',
          'error_message': e.toString(),
          'completed_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      rethrow;
    }
  }
}
