import 'dart:convert';
import 'package:http/http.dart' as http;
import '../core/database/database_service.dart';
import '../core/security/command_validator.dart';
import '../core/security/credential_store.dart';

class AiProposedAction {
  final String summary;
  final String? command;
  final String? targetPath;
  final bool isDestructive;

  const AiProposedAction({
    required this.summary,
    this.command,
    this.targetPath,
    this.isDestructive = false,
  });

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'command': command,
        'targetPath': targetPath,
        'isDestructive': isDestructive,
      };
}

class AiResponse {
  final String message;
  final String provider;
  final AiProposedAction? proposedAction;

  const AiResponse({
    required this.message,
    required this.provider,
    this.proposedAction,
  });
}

/// Configurable AI Assistant with a local deterministic fallback.
/// Never executes commands directly; always returns approval-gated proposals
/// and never sends source code or secrets to external providers.
class AiAssistantService {
  static const String apiKeySecret = 'ai_provider_api_key';
  final DatabaseService _db;
  final CredentialStore _creds;

  AiAssistantService(this._db, this._creds);

  Future<bool> isEnabled() async =>
      ((await _db.getSetting('ai_enabled')) ?? 'true') == 'true';

  Future<String> getProvider() async =>
      (await _db.getSetting('ai_provider')) ?? 'local';

  Future<void> saveApiKey(String key) => _creds.writeSecret(apiKeySecret, key.trim());

  Future<bool> hasApiKey() => _creds.hasSecret(apiKeySecret);

  Future<AiResponse> ask(String prompt) async {
    final enabled = await isEnabled();
    if (!enabled) {
      return const AiResponse(
        message: 'AI Assistant is currently disabled in Settings.',
        provider: 'disabled',
      );
    }

    final cleanPrompt = CommandValidator.redactSecrets(prompt.trim());
    final provider = await getProvider();

    await _saveMessage('user', cleanPrompt, provider: provider);

    AiResponse response;
    if (provider == 'openai_compatible') {
      try {
        response = await _callOpenAiCompatible(cleanPrompt);
      } catch (e) {
        final fallback = await _localRespond(cleanPrompt);
        response = AiResponse(
          message:
              'External AI request failed ($e). Using local assistant fallback:\n\n${fallback.message}',
          provider: 'local-fallback',
          proposedAction: fallback.proposedAction,
        );
      }
    } else {
      response = await _localRespond(cleanPrompt);
    }

    await _saveMessage(
      'assistant',
      response.message,
      provider: response.provider,
      proposedAction: response.proposedAction,
    );
    return response;
  }

  Future<AiResponse> _localRespond(String prompt) async {
    final lower = prompt.toLowerCase();
    final db = await _db.database;

    // 1. Check projects query
    if (lower.contains('project') ||
        lower.contains('list') ||
        lower.contains('flutter') ||
        lower.contains('angular') ||
        lower.contains('laravel')) {
      final rows = await db.query('projects', orderBy: 'name ASC');
      if (rows.isEmpty) {
        return const AiResponse(
          message:
              'No projects are indexed yet. Open the **Projects** tab and click **Scan Projects** to discover your local repositories.',
          provider: 'local',
        );
      }
      final filter = lower.contains('flutter')
          ? 'flutter'
          : lower.contains('angular')
              ? 'angular'
              : lower.contains('laravel')
                  ? 'laravel'
                  : null;
      final filtered = filter == null
          ? rows
          : rows
              .where((r) =>
                  (r['technology'] as String? ?? '').toLowerCase() == filter)
              .toList();
      final lines = filtered
          .map((r) => '- **${r['name']}** (${r['technology']}) — `${r['path']}`')
          .join('\n');
      return AiResponse(
        message: 'Found ${filtered.length} matching project(s):\n$lines',
        provider: 'local',
      );
    }

    // 2. Check build error / latest build
    if (lower.contains('build') || lower.contains('apk') || lower.contains('error')) {
      final builds = await db.query(
        'build_history',
        orderBy: 'started_at DESC',
        limit: 1,
      );
      if (builds.isEmpty) {
        return const AiResponse(
          message: 'No APK/AAB build history recorded yet.',
          provider: 'local',
        );
      }
      final b = builds.first;
      return AiResponse(
        message:
            'Latest build: **${b['project_name']}** (`${b['build_type']}`) — Status: **${b['status']}**.\n'
            '${b['error_message'] != null ? 'Error: `${b['error_message']}`' : 'No error recorded.'}',
        provider: 'local',
      );
    }

    // 3. Check backup status
    if (lower.contains('backup')) {
      final backups = await db.query(
        'backups',
        orderBy: 'started_at DESC',
        limit: 3,
      );
      if (backups.isEmpty) {
        return const AiResponse(
          message: 'No backups have been created yet. Go to **Backups** to run your first verified backup.',
          provider: 'local',
        );
      }
      final summary = backups
          .map((b) =>
              '- **${b['project_name']}** (${b['backup_type']}): ${b['status']} (verified=${b['verified'] == 1})')
          .join('\n');
      return AiResponse(
        message: 'Recent backups:\n$summary',
        provider: 'local',
      );
    }

    // 4. Start backend proposal (never executes directly)
    if (lower.contains('start') || lower.contains('backend')) {
      final projects = await db.query('projects');
      for (final p in projects) {
        final name = (p['name'] as String).toLowerCase();
        if (lower.contains(name)) {
          return AiResponse(
            message:
                'I found project **${p['name']}** (${p['technology']}). Use the **Backend Launcher** to approve and start its service safely.',
            provider: 'local',
            proposedAction: AiProposedAction(
              summary: 'Open Backend Launcher for ${p['name']}',
              targetPath: p['path'] as String,
            ),
          );
        }
      }
    }

    // 5. System health
    if (lower.contains('cpu') || lower.contains('ram') || lower.contains('disk') || lower.contains('health')) {
      final snaps = await db.query('system_snapshots', orderBy: 'recorded_at DESC', limit: 1);
      if (snaps.isEmpty) {
        return const AiResponse(
          message: 'No system snapshot captured yet. Open **System Monitor** to refresh live metrics.',
          provider: 'local',
        );
      }
      final s = snaps.first;
      return AiResponse(
        message:
            'Latest snapshot: CPU **${s['cpu_percent']}%**, RAM **${s['ram_percent']}%** '
            '(${s['ram_available_mb']} MB free of ${s['ram_total_mb']} MB).',
        provider: 'local',
      );
    }

    return const AiResponse(
      message:
          'I am running in **local mode** (no external API key required, no data leaves your PC).\n'
          'Try asking:\n'
          '- "List my Flutter projects"\n'
          '- "Explain my latest build error"\n'
          '- "Show recent backups"\n'
          '- "Check system health"\n'
          '- "Start medibook backend"',
      provider: 'local',
    );
  }

  Future<AiResponse> _callOpenAiCompatible(String prompt) async {
    final key = await _creds.readSecret(apiKeySecret);
    final baseUrl = (await _db.getSetting('ai_base_url'))?.trim() ?? '';
    final model = (await _db.getSetting('ai_model'))?.trim() ?? 'gpt-4o-mini';
    if (key == null || key.isEmpty || baseUrl.isEmpty) {
      throw StateError('AI base URL or API key not configured.');
    }

    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/$'), '')}/chat/completions');
    final resp = await http.post(
      uri,
      headers: {
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': model,
        'messages': [
          {
            'role': 'system',
            'content':
                'You are the WSAC Windows developer assistant. Never claim to execute commands directly; only propose safe actions for explicit user approval.',
          },
          {'role': 'user', 'content': prompt},
        ],
      }),
    );

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('HTTP ${resp.statusCode}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final content = data['choices']?[0]?['message']?['content'] as String? ?? '';
    return AiResponse(
      message: CommandValidator.redactSecrets(content),
      provider: model,
    );
  }

  Future<void> _saveMessage(
    String role,
    String content, {
    required String provider,
    AiProposedAction? proposedAction,
  }) async {
    final db = await _db.database;
    await db.insert('ai_conversations', {
      'role': role,
      'content': content,
      'proposed_action_json':
          proposedAction != null ? jsonEncode(proposedAction.toJson()) : null,
      'provider': provider,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, Object?>>> getHistory() async {
    final db = await _db.database;
    return db.query('ai_conversations', orderBy: 'id ASC', limit: 100);
  }

  Future<void> clearHistory() async {
    final db = await _db.database;
    await db.delete('ai_conversations');
  }
}
