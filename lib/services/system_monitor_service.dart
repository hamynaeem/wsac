import 'dart:convert';
import 'dart:io';
import '../core/database/database_service.dart';
import '../core/models/models.dart';

/// Controlled PowerShell Windows system monitoring service.
/// Reads real CPU, RAM, Disk, Battery, Network, and Uptime metrics.
class SystemMonitorService {
  final DatabaseService _db;

  SystemMonitorService(this._db);

  Future<SystemSnapshot> captureSnapshot({bool persist = true}) async {
    const script = r'''
$cpu = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
if ($null -eq $cpu) { $cpu = 0 }
$os = Get-CimInstance Win32_OperatingSystem
$totalMb = [math]::Round($os.TotalVisibleMemorySize / 1024, 1)
$availMb = [math]::Round($os.FreePhysicalMemory / 1024, 1)
$ramPct = if ($totalMb -gt 0) { [math]::Round((($totalMb - $availMb) / $totalMb) * 100, 1) } else { 0 }
$uptime = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds
$disks = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' } | ForEach-Object {
  $tot = [math]::Round($_.TotalSize / 1GB, 2)
  $free = [math]::Round($_.AvailableFreeSpace / 1GB, 2)
  $used = if ($tot -gt 0) { [math]::Round((($tot - $free) / $tot) * 100, 1) } else { 0 }
  @{ drive = $_.Name; totalGb = $tot; freeGb = $free; usedPercent = $used }
}
$bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
$batPct = if ($null -ne $bat) { [int]$bat.EstimatedChargeRemaining } else { $null }
$charging = if ($null -ne $bat) { $bat.BatteryStatus -eq 2 } else { $null }
$net = [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()
@{
  cpuPercent = [double]$cpu
  ramPercent = [double]$ramPct
  ramTotalMb = [double]$totalMb
  ramAvailableMb = [double]$availMb
  disks = @($disks)
  batteryPercent = $batPct
  isCharging = $charging
  networkConnected = [bool]$net
  uptimeSeconds = $uptime
} | ConvertTo-Json -Depth 4 -Compress
''';

    final res = await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      stdoutEncoding: utf8,
      runInShell: false,
    );

    if (res.exitCode != 0) {
      throw StateError('Failed to query Windows system metrics: ${res.stderr}');
    }

    final map = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
    final disksRaw = (map['disks'] as List?) ?? [];
    final disks = disksRaw
        .map((e) => DiskInfo.fromJson(e as Map<String, dynamic>))
        .toList();

    final snap = SystemSnapshot(
      cpuPercent: (map['cpuPercent'] as num? ?? 0).toDouble(),
      ramPercent: (map['ramPercent'] as num? ?? 0).toDouble(),
      ramTotalMb: (map['ramTotalMb'] as num? ?? 0).toDouble(),
      ramAvailableMb: (map['ramAvailableMb'] as num? ?? 0).toDouble(),
      disks: disks,
      batteryPercent: map['batteryPercent'] as int?,
      isCharging: map['isCharging'] as bool?,
      networkConnected: map['networkConnected'] as bool? ?? true,
      uptimeSeconds: map['uptimeSeconds'] as int? ?? 0,
      recordedAt: DateTime.now(),
    );

    if (persist) {
      final db = await _db.database;
      await db.insert('system_snapshots', {
        'cpu_percent': snap.cpuPercent,
        'ram_percent': snap.ramPercent,
        'ram_total_mb': snap.ramTotalMb,
        'ram_available_mb': snap.ramAvailableMb,
        'disk_json': jsonEncode(disks.map((d) => d.toJson()).toList()),
        'battery_percent': snap.batteryPercent,
        'is_charging': snap.isCharging == null ? null : (snap.isCharging! ? 1 : 0),
        'network_connected': snap.networkConnected ? 1 : 0,
        'uptime_seconds': snap.uptimeSeconds,
        'recorded_at': snap.recordedAt.toIso8601String(),
      });
    }

    return snap;
  }

  Future<List<Map<String, dynamic>>> getTopProcesses({int limit = 15}) async {
    final script = '''
Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First $limit Name, Id, @{Name='RamMB';Expression={[math]::Round(\$_.WorkingSet64/1MB,1)}} | ConvertTo-Json -Compress
''';
    final res = await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      stdoutEncoding: utf8,
      runInShell: false,
    );
    if (res.exitCode != 0) return const [];
    final out = (res.stdout as String).trim();
    if (out.isEmpty) return const [];
    final decoded = jsonDecode(out);
    if (decoded is List) {
      return decoded.cast<Map<String, dynamic>>();
    }
    return [decoded as Map<String, dynamic>];
  }
}
