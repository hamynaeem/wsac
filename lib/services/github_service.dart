import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../core/database/database_service.dart';
import '../core/security/command_validator.dart';
import '../core/security/credential_store.dart';

class GitStatusInfo {
  final bool isRepo;
  final String? branch;
  final String? remoteUrl;
  final String? owner;
  final String? repo;
  final List<String> uncommittedChanges;
  final List<String> recentCommits;

  const GitStatusInfo({
    required this.isRepo,
    this.branch,
    this.remoteUrl,
    this.owner,
    this.repo,
    this.uncommittedChanges = const [],
    this.recentCommits = const [],
  });
}

class GitHubReleaseResult {
  final String htmlUrl;
  final String? downloadUrl;
  final String tagName;

  const GitHubReleaseResult({
    required this.htmlUrl,
    this.downloadUrl,
    required this.tagName,
  });
}

/// Integrates Git CLI (read-only status/log/branch/remote) and GitHub REST API
/// for approval-gated releases and APK/AAB asset uploads.
class GitHubService {
  static const String tokenKey = 'github_pat';
  final DatabaseService _db;
  final CredentialStore _creds;

  GitHubService(this._db, this._creds);

  Future<bool> hasToken() => _creds.hasSecret(tokenKey);

  Future<void> saveToken(String token) async {
    await _creds.writeSecret(tokenKey, token.trim());
    await _db.log('github', 'info', 'GitHub token updated in Windows DPAPI store.');
  }

  Future<void> clearToken() async {
    await _creds.deleteSecret(tokenKey);
    await _db.log('github', 'info', 'GitHub token removed from Windows DPAPI store.');
  }

  Future<GitStatusInfo> inspectRepository(String projectPath) async {
    final check = CommandValidator.validateSafePath(projectPath);
    if (!check.isValid) return const GitStatusInfo(isRepo: false);

    final gitDir = Directory(p.join(projectPath, '.git'));
    if (!await gitDir.exists()) return const GitStatusInfo(isRepo: false);

    Future<String> runGit(List<String> args) async {
      final res = await Process.run('git', args, workingDirectory: projectPath);
      return res.exitCode == 0 ? (res.stdout as String).trim() : '';
    }

    final branch = await runGit(['rev-parse', '--abbrev-ref', 'HEAD']);
    final remote = await runGit(['config', '--get', 'remote.origin.url']);
    final statusOut = await runGit(['status', '--porcelain']);
    final logOut = await runGit(['log', '-n', '10', '--oneline']);

    final (owner, repo) = parseGitHubRemote(remote);

    return GitStatusInfo(
      isRepo: true,
      branch: branch.isEmpty ? null : branch,
      remoteUrl: remote.isEmpty ? null : remote,
      owner: owner,
      repo: repo,
      uncommittedChanges: statusOut.isEmpty
          ? const []
          : statusOut.split('\n').where((l) => l.trim().isNotEmpty).toList(),
      recentCommits: logOut.isEmpty
          ? const []
          : logOut.split('\n').where((l) => l.trim().isNotEmpty).toList(),
    );
  }

  static (String? owner, String? repo) parseGitHubRemote(String remoteUrl) {
    final https = RegExp(r'github\.com[:/]([^/]+)/([^/]+?)(?:\.git)?$');
    final m = https.firstMatch(remoteUrl.trim());
    if (m != null) return (m.group(1), m.group(2));
    return (null, null);
  }

  String generateReleaseNotes(GitStatusInfo info, String tagName) {
    final buf = StringBuffer()
      ..writeln('## Release $tagName')
      ..writeln()
      ..writeln('Branch: `${info.branch ?? "unknown"}`')
      ..writeln();
    if (info.recentCommits.isNotEmpty) {
      buf.writeln('### Changes');
      for (final c in info.recentCommits) {
        buf.writeln('- $c');
      }
    } else {
      buf.writeln('No recent commits detected.');
    }
    return buf.toString();
  }

  /// Creates a GitHub release and optionally uploads a verified APK/AAB artifact.
  /// Must ONLY be called after explicit user approval in the UI.
  Future<GitHubReleaseResult> publishRelease({
    required int projectId,
    required String owner,
    required String repo,
    required String tagName,
    required String title,
    required String releaseNotes,
    String? artifactPath,
  }) async {
    final token = await _creds.readSecret(tokenKey);
    if (token == null || token.isEmpty) {
      throw StateError('GitHub Personal Access Token is not configured.');
    }

    if (artifactPath != null && CommandValidator.isSensitiveFile(artifactPath)) {
      throw StateError('Refusing to upload sensitive file to GitHub.');
    }

    final uri = Uri.https('api.github.com', '/repos/$owner/$repo/releases');
    final resp = await http.post(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'Content-Type': 'application/json',
        'X-GitHub-Api-Version': '2022-11-28',
      },
      body: jsonEncode({
        'tag_name': tagName,
        'name': title,
        'body': releaseNotes,
        'draft': false,
        'prerelease': false,
      }),
    );

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final err = CommandValidator.redactSecrets(resp.body);
      throw HttpException('GitHub API error (${resp.statusCode}): $err');
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final htmlUrl = data['html_url'] as String? ?? '';
    String? downloadUrl;

    if (artifactPath != null && artifactPath.isNotEmpty) {
      final file = File(artifactPath);
      if (await file.exists()) {
        final uploadUrlTemplate = (data['upload_url'] as String? ?? '')
            .replaceAll(RegExp(r'\{.*\}$'), '');
        if (uploadUrlTemplate.isNotEmpty) {
          final fileName = p.basename(artifactPath);
          final uploadUri = Uri.parse('$uploadUrlTemplate?name=$fileName');
          final bytes = await file.readAsBytes();
          final uploadResp = await http.post(
            uploadUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/vnd.github+json',
              'Content-Type': 'application/octet-stream',
            },
            body: bytes,
          );
          if (uploadResp.statusCode >= 200 && uploadResp.statusCode < 300) {
            final asset = jsonDecode(uploadResp.body) as Map<String, dynamic>;
            downloadUrl = asset['browser_download_url'] as String?;
          }
        }
      }
    }

    final db = await _db.database;
    await db.insert('github_releases', {
      'project_id': projectId,
      'tag_name': tagName,
      'title': title,
      'release_notes': releaseNotes,
      'artifact_path': artifactPath,
      'download_url': downloadUrl,
      'html_url': htmlUrl,
      'status': 'published',
      'created_at': DateTime.now().toIso8601String(),
    });

    await _db.log(
      'github',
      'info',
      'Published release $tagName for $owner/$repo -> $htmlUrl',
      projectId: projectId,
    );

    return GitHubReleaseResult(
      htmlUrl: htmlUrl,
      downloadUrl: downloadUrl,
      tagName: tagName,
    );
  }

  Future<List<Map<String, Object?>>> getReleaseHistory() async {
    final db = await _db.database;
    return db.query('github_releases', orderBy: 'created_at DESC', limit: 50);
  }
}
