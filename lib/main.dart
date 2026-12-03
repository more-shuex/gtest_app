import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'config.dart';
import 'test_controller.dart';

void main() {
  runApp(const GpsGsvApp());
}

class GpsGsvApp extends StatelessWidget {
  const GpsGsvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GPS GSV Tester',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ctrl = TestController();
  final logScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    ctrl.addListener(_onChange);
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (logScroll.hasClients) {
        logScroll.jumpTo(logScroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    ctrl.removeListener(_onChange);
    ctrl.dispose();
    logScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('GPS / GSV 自動連線測試')),
      body: SafeArea(
        child: Column(
          children: [
            StreamBuilder<BluetoothAdapterState>(
              stream: FlutterBluePlus.adapterState,
              initialData: FlutterBluePlus.adapterStateNow,
              builder: (_, snap) => snap.data == BluetoothAdapterState.on
                  ? const SizedBox.shrink()
                  : Container(
                      width: double.infinity,
                      color: Colors.red.shade100,
                      padding: const EdgeInsets.all(8),
                      child: Text('藍牙狀態: ${snap.data?.name ?? "unknown"}'),
                    ),
            ),
            _buttons(),
            _statusCard(),
            Expanded(child: _logPanel()),
          ],
        ),
      ),
    );
  }

  Widget _modeButton(TestMode m, Color color) {
    final active = ctrl.mode == m;
    return Expanded(
      child: SizedBox(
        height: 64,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: active ? color : color.withValues(alpha: 0.75),
            side: active
                ? const BorderSide(color: Colors.black87, width: 3)
                : BorderSide.none,
          ),
          // 執行中不能切換，要先按停止
          onPressed: ctrl.running ? null : () => ctrl.start(m),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(m.label,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold)),
              Text(m.targetName, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buttons() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          _modeButton(TestMode.gps, Colors.blue.shade700),
          const SizedBox(width: 8),
          _modeButton(TestMode.gsv, Colors.deepPurple.shade600),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 64,
              child: FilledButton(
                style:
                    FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                onPressed: ctrl.running ? ctrl.stop : null,
                child: const Text('停止',
                    style:
                        TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusCard() {
    final running = ctrl.running;
    final who = ctrl.lastWho;
    return Card(
      margin: const EdgeInsets.all(8),
      color: running ? Colors.green.shade50 : Colors.grey.shade100,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (running)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                Expanded(
                  child: Text(ctrl.status,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('裝置: ${ctrl.currentDevice ?? "-"}',
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Text('WHO 回應: '),
                Expanded(
                  child: Text(who ?? '-',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          color: who == null
                              ? Colors.grey
                              : who.toUpperCase().contains('GPS')
                                  ? Colors.blue.shade800
                                  : Colors.deepPurple.shade700)),
                ),
                Text('RSSI: ${ctrl.lastRssi ?? "-"}',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                '第 ${ctrl.round} 輪   成功 ${ctrl.okCount}   失敗 ${ctrl.failCount}'),
          ],
        ),
      ),
    );
  }

  Widget _logPanel() {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Text('記錄',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              const Spacer(),
              IconButton(
                tooltip: '清除',
                icon: const Icon(Icons.delete_outline,
                    color: Colors.white70, size: 18),
                onPressed: ctrl.clearLog,
              ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              controller: logScroll,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: ctrl.log.length,
              itemBuilder: (_, i) {
                final s = ctrl.log[i];
                final color = s.contains('] RX:')
                    ? Colors.greenAccent
                    : s.contains('] TX:')
                        ? Colors.lightBlueAccent
                        : Colors.white70;
                return SelectableText(s,
                    style: TextStyle(
                        color: color, fontFamily: 'monospace', fontSize: 12));
              },
            ),
          ),
        ],
      ),
    );
  }
}
