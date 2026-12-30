import 'dart:io';
import 'package:path/path.dart' as p;
import '../constants/app_constants.dart';

class ValidationResult {
  final bool isValid;
  final String? reason;

  const ValidationResult.ok()
      : isValid = true,
        reason = null;

  const ValidationResult.denied(this.reason) : isValid = false;
}

/// Security validator enforcing allowlisted executables, path safety,
/// symlink protection, and secret redaction for all WSAC operations.
class CommandValidator {
  static final List<RegExp> _secretPatterns = [
    RegExp(r'(ghp_[A-Za-z0-9]{20,})'),
    RegExp(r'(github_pat_[A-Za-z0-9_]{20,})'),
    RegExp(r'(sk-[A-Za-z0-9_\-]{20,})'),
    RegExp(r'(AIza[0-9A-Za-z_\-]{20,})'),
    RegExp(r'(Bearer\s+)[A-Za-z0-9\-_\.]+', caseSensitive: false),
    RegExp(
      r'((?:password|passwd|secret|api_key|apikey|token|storePassword|keyPassword)\s*[=:]\s*)([^\s,;"]+)',
      caseSensitive: false,
    ),
  ];

  static final RegExp _shellMetaChars = RegExp(r'[;&|`$<>]');

  /// Validates an executable name or path against the WSAC allowlist.
  static ValidationResult validateExecutable(String executable) {
    final trimmed = executable.trim();
    if (trimmed.isEmpty) {
      return const ValidationResult.denied('Executable cannot be empty.');
    }
    if (_shellMetaChars.hasMatch(trimmed)) {
      return const ValidationResult.denied(
        'Executable contains disallowed shell metacharacters.',
      );
    }
    final baseName = p.basename(trimmed).toLowerCase();
    if (!AppConstants.allowedExecutables.contains(baseName)) {
      return ValidationResult.denied(
        'Executable "$baseName" is not in the WSAC security allowlist.',
      );
    }
    return const ValidationResult.ok();
  }

  /// Validates command arguments to block dangerous shell chaining/redirection.
  static ValidationResult validateArguments(List<String> args) {
    for (final arg in args) {
      if (arg.contains('\n') || arg.contains('\r') || arg.contains('\x00')) {
        return const ValidationResult.denied(
          'Command arguments cannot contain newlines or null bytes.',
        );
      }
      if (arg.contains('&&') || arg.contains('||') || arg.contains('`')) {
        return const ValidationResult.denied(
          'Command chaining operators are not allowed.',
        );
      }
    }
    return const ValidationResult.ok();
  }

  /// Parses a command string into executable + arguments cleanly.
  static (String executable, List<String> args) parseCommandLine(String command) {
    final tokens = <String>[];
    final buffer = StringBuffer();
    var inQuotes = false;
    var quoteChar = '';

    for (var i = 0; i < command.length; i++) {
      final ch = command[i];
      if ((ch == '"' || ch == "'") && (!inQuotes || ch == quoteChar)) {
        if (inQuotes) {
          inQuotes = false;
          quoteChar = '';
        } else {
          inQuotes = true;
          quoteChar = ch;
        }
        continue;
      }
      if (ch == ' ' && !inQuotes) {
        if (buffer.isNotEmpty) {
          tokens.add(buffer.toString());
          buffer.clear();
        }
        continue;
      }
      buffer.write(ch);
    }
    if (buffer.isNotEmpty) {
      tokens.add(buffer.toString());
    }
    if (tokens.isEmpty) {
      return ('', const []);
    }
    return (tokens.first, tokens.sublist(1));
  }

  /// Validates a filesystem path is not a Windows system directory or traversal attempt.
  static ValidationResult validateSafePath(String targetPath, {String? mustBeWithin}) {
    final trimmed = targetPath.trim();
    if (trimmed.isEmpty) {
      return const ValidationResult.denied('Path cannot be empty.');
    }
    if (trimmed.contains('\x00')) {
      return const ValidationResult.denied('Path contains invalid characters.');
    }

    final normalized = p.normalize(p.absolute(trimmed));
    final lower = normalized.toLowerCase();

    for (final sysDir in AppConstants.protectedSystemDirectories) {
      final sysLower = p.normalize(sysDir).toLowerCase();
      if (lower == sysLower || lower.startsWith('$sysLower\\')) {
        return ValidationResult.denied(
          'Protected Windows system directory is blocked: $normalized',
        );
      }
    }

    if (mustBeWithin != null) {
      final rootNorm = p.normalize(p.absolute(mustBeWithin)).toLowerCase();
      if (lower != rootNorm && !lower.startsWith('$rootNorm\\')) {
        return ValidationResult.denied(
          'Path escapes allowed root directory ($mustBeWithin).',
        );
      }
    }

    return const ValidationResult.ok();
  }

  /// Checks whether a file path is a symlink / reparse point.
  static bool isSymlink(String entityPath) {
    try {
      return FileSystemEntity.isLinkSync(entityPath);
    } catch (_) {
      return false;
    }
  }

  /// Returns true if a file should be excluded from backups as sensitive.
  static bool isSensitiveFile(String filePath) {
    final base = p.basename(filePath).toLowerCase();
    if (AppConstants.sensitiveFileNames
        .any((name) => name.toLowerCase() == base)) {
      return true;
    }
    if (base.startsWith('.env.') && base != '.env.example') {
      return true;
    }
    final ext = p.extension(base).toLowerCase();
    return AppConstants.sensitiveExtensions.contains(ext);
  }

  /// Redacts tokens, API keys, and passwords from log output.
  static String redactSecrets(String input) {
    var result = input;
    for (final pattern in _secretPatterns) {
      result = result.replaceAllMapped(pattern, (m) {
        if (m.groupCount >= 2 && m.group(1) != null) {
          return '${m.group(1)}[REDACTED]';
        }
        return '[REDACTED]';
      });
    }
    return result;
  }
}
