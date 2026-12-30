import 'dart:async';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class SystemMonitorScreen extends ConsumerStatefulWidget {
  const SystemMonitorScreen({super.key});

  @override
  ConsumerState<SystemMonitorScreen> createState() => _SystemMonitorScreenState();
}

class _SystemMonitorScreenState extends ConsumerState<SystemMonitorScreen> {
  final List<double> _cpuHistory = [];
  final List<double> _ramHistory = [];
  SystemSnapshot? _current;
  List<Map<String, dynamic>> _processes = [];
  Timer? _timer;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final svc = ref.read(systemMonitorServiceProvider);
      final snap = await svc.captureSnapshot();
      final procs = await svc.getTopProcesses(limit: 12);
      if (!mounted) return;
      setState(() {
        _current = snap;
        _processes = procs;
        _cpuHistory.add(snap.cpuPercent);
        _ramHistory.add(snap.ramPercent);
        if (_cpuHistory.length > 20) _cpuHistory.removeAt(0);
        if (_ramHistory.length > 20) _ramHistory.removeAt(0);
      });
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _current;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Real-Time Windows Telemetry',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh Now'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (snap == null)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            Row(
              children: [
                Expanded(child: _MetricCard('CPU Usage', '${snap.cpuPercent.toStringAsFixed(1)}%', AppTheme.seedBlue)),
                const SizedBox(width: 12),
                Expanded(child: _MetricCard('RAM Usage', '${snap.ramPercent.toStringAsFixed(1)}% (${(snap.ramAvailableMb / 1024).toStringAsFixed(1)} GB free)', AppTheme.accentTeal)),
                const SizedBox(width: 12),
                Expanded(child: _MetricCard('Battery', snap.batteryPercent != null ? '${snap.batteryPercent}%${snap.isCharging == true ? " (Charging)" : ""}' : 'AC / Desktop', AppTheme.successGreen)),
                const SizedBox(width: 12),
                Expanded(child: _MetricCard('Network', snap.networkConnected ? 'Connected' : 'Offline', snap.networkConnected ? AppTheme.successGreen : AppTheme.dangerRed)),
              ],
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('CPU & RAM History (%)', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 180,
                      child: LineChart(
                        LineChartData(
                          minY: 0,
                          maxY: 100,
                          gridData: const FlGridData(show: true),
                          titlesData: const FlTitlesData(
                            topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              spots: [
                                for (var i = 0; i < _cpuHistory.length; i++)
                                  FlSpot(i.toDouble(), _cpuHistory[i]),
                              ],
                              color: AppTheme.seedBlue,
                              isCurved: true,
                              barWidth: 2.5,
                              dotData: const FlDotData(show: false),
                            ),
                            LineChartBarData(
                              spots: [
                                for (var i = 0; i < _ramHistory.length; i++)
                                  FlSpot(i.toDouble(), _ramHistory[i]),
                              ],
                              color: AppTheme.accentTeal,
                              isCurved: true,
                              barWidth: 2.5,
                              dotData: const FlDotData(show: false),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Storage Drives', style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 10),
                          ...snap.disks.map((d) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text('${d.drive} (${d.freeGb.toStringAsFixed(1)} GB free / ${d.totalGb.toStringAsFixed(1)} GB)'),
                                        const Spacer(),
                                        Text('${d.usedPercent.toStringAsFixed(0)}%',
                                            style: TextStyle(
                                              color: d.freeGb < 15 ? AppTheme.dangerRed : null,
                                              fontWeight: FontWeight.w600,
                                            )),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    LinearProgressIndicator(
                                      value: (d.usedPercent / 100).clamp(0.0, 1.0),
                                      color: d.freeGb < 15 ? AppTheme.dangerRed : AppTheme.seedBlue,
                                    ),
                                  ],
                                ),
                              )),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Top Processes (RAM)', style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 8),
                          ..._processes.map((p) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${p['Name']} (PID ${p['Id']})', style: const TextStyle(fontSize: 12)),
                                trailing: Text('${p['RamMB']} MB', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                              )),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _MetricCard(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 6),
            Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      ),
    );
  }
}
