import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Secure Windows credential store backed by Windows DPAPI (CurrentUser scope)
/// via PowerShell `ConvertFrom-SecureString` / `ConvertTo-SecureString`.
/// Secrets are encrypted per-user by the OS and never stored in plaintext or SQLite.
class CredentialStore {
  static const String _keyPattern = r'^[a-zA-Z0-9_\-\.]+$';

  Future<Directory> _getVaultDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'vault'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  void _validateKey(String key) {
    if (!RegExp(_keyPattern).hasMatch(key)) {
      throw ArgumentError('Invalid credential key format.');
    }
  }

  Future<void> writeSecret(String key, String value) async {
    _validateKey(key);
    if (value.isEmpty) {
      await deleteSecret(key);
      return;
    }
    final dir = await _getVaultDir();
    final outFile = File(p.join(dir.path, '$key.dpapi'));

    // Pass secret via stdin to avoid leaking it in process arguments / command history.
    final script =
        '\$s = [Console]::In.ReadToEnd(); '
        'if (\$s.Length -eq 0) { exit 1 }; '
        '\$sec = ConvertTo-SecureString -String \$s -AsPlainText -Force; '
        '\$enc = ConvertFrom-SecureString -SecureString \$sec; '
        '[IO.File]::WriteAllText(\$args[0], \$enc)';

    final proc = await Process.start(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script, outFile.path],
      runInShell: false,
    );
    proc.stdin.write(value);
    await proc.stdin.close();
    final exitCode = await proc.exitCode;
    if (exitCode != 0) {
      throw StateError('Failed to encrypt credential with Windows DPAPI.');
    }
  }

  Future<String?> readSecret(String key) async {
    _validateKey(key);
    final dir = await _getVaultDir();
    final file = File(p.join(dir.path, '$key.dpapi'));
    if (!await file.exists()) return null;

    final script =
        '\$enc = [IO.File]::ReadAllText(\$args[0]).Trim(); '
        'if ([string]::IsNullOrEmpty(\$enc)) { exit 0 }; '
        '\$sec = ConvertTo-SecureString -String \$enc; '
        '\$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(\$sec); '
        'try { [Console]::Out.Write([Runtime.InteropServices.Marshal]::PtrToStringAuto(\$bstr)) } '
        'finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR(\$bstr) }';

    final result = await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script, file.path],
      stdoutEncoding: utf8,
      runInShell: false,
    );
    if (result.exitCode != 0) return null;
    final val = (result.stdout as String).trim();
    return val.isEmpty ? null : val;
  }

  Future<bool> hasSecret(String key) async {
    _validateKey(key);
    final dir = await _getVaultDir();
    return File(p.join(dir.path, '$key.dpapi')).exists();
  }

  Future<void> deleteSecret(String key) async {
    _validateKey(key);
    final dir = await _getVaultDir();
    final file = File(p.join(dir.path, '$key.dpapi'));
    if (await file.exists()) {
      await file.delete();
    }
  }
}
