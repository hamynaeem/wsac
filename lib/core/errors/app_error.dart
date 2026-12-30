/// Structured application error representation for WSAC.
/// Ensures consistent user-friendly messages, secret-safe technical details,
/// and recovery guidance across every module.
enum ErrorCategory {
  validation,
  filesystem,
  permission,
  database,
  process,
  network,
  timeout,
  cancelled,
  security,
  unexpected,
}

class AppError implements Exception {
  final String module;
  final String operation;
  final ErrorCategory category;
  final String userMessage;
  final String? technicalDetails;
  final String? recoveryHint;
  final DateTime timestamp;

  AppError({
    required this.module,
    required this.operation,
    required this.category,
    required this.userMessage,
    this.technicalDetails,
    this.recoveryHint,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  factory AppError.fromException(
    Object error, {
    required String module,
    required String operation,
    String? recoveryHint,
  }) {
    if (error is AppError) return error;
    final msg = error.toString();
    final lower = msg.toLowerCase();

    ErrorCategory cat = ErrorCategory.unexpected;
    String userMsg = 'An unexpected error occurred during $operation.';
    String? hint = recoveryHint;

    if (lower.contains('access is denied') || lower.contains('permission')) {
      cat = ErrorCategory.permission;
      userMsg = 'Permission denied while attempting $operation.';
      hint ??= 'Check folder permissions or ensure no other app locks the file.';
    } else if (lower.contains('no such file') || lower.contains('not found')) {
      cat = ErrorCategory.filesystem;
      userMsg = 'A required file or directory could not be found.';
      hint ??= 'Verify the path still exists and re-scan projects if needed.';
    } else if (lower.contains('timeout')) {
      cat = ErrorCategory.timeout;
      userMsg = 'The operation timed out before completing.';
      hint ??= 'Retry the operation or check if an external tool is stalled.';
    } else if (lower.contains('cancel')) {
      cat = ErrorCategory.cancelled;
      userMsg = 'The operation was cancelled by the user.';
    } else if (lower.contains('sqlite') || lower.contains('database')) {
      cat = ErrorCategory.database;
      userMsg = 'A local database error occurred during $operation.';
      hint ??= 'Run the database integrity check from Settings.';
    } else if (lower.contains('socket') || lower.contains('http') || lower.contains('network')) {
      cat = ErrorCategory.network;
      userMsg = 'Network request failed during $operation.';
      hint ??= 'Check your internet connection and API credentials.';
    } else if (lower.contains('securityexception') || lower.contains('allowlist') || lower.contains('blocked')) {
      cat = ErrorCategory.security;
      userMsg = 'Operation blocked by WSAC security policy.';
    }

    return AppError(
      module: module,
      operation: operation,
      category: cat,
      userMessage: userMsg,
      technicalDetails: msg,
      recoveryHint: hint,
    );
  }

  @override
  String toString() =>
      '[$module::$operation] (${category.name}) $userMessage';
}
