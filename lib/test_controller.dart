import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'config.dart';

/// Nordic UART Service UUIDs
final Guid kNusService = Guid('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
final Guid kNusRx = Guid('6E400002-B5A3-F393-E0A9-E50E24DCCA9E'); // APP -> 裝置 (write)
final Guid kNusTx = Guid('6E400003-B5A3-F393-E0A9-E50E24DCCA9E'); // 裝置 -> APP (notify)

/// 使用者按「停止」時丟出，用來跳出整個流程
class _Stopped implements Exception {}

/// 取得裝置名稱 (廣播名稱優先)
String deviceName(ScanResult r) {
  final adv = r.advertisementData.advName;
  return adv.isNotEmpty ? adv : r.device.platformName;
}

class TestController extends ChangeNotifier {
  // ---- 畫面顯示用 ----
  TestMode? mode; // 目前執行中的模式，null = 停止
  String status = '待機';
  String? currentDevice;
  String? lastWho; // 最近一次 $WHO 的回應
  int? lastRssi;
  int round = 0;
  int okCount = 0;
  int failCount = 0;
  final List<String> log = [];

  bool get running => mode != null;

  // ---- 內部 ----
  int _session = 0; // 每按一次開始 +1，舊的流程看到不一樣就結束
  Completer<void> _stopSignal = Completer<void>();
  BluetoothDevice? _device;
  BluetoothCharacteristic? _rx;
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  String _rxBuf = '';
  bool Function(String line)? _linePredicate;
  Completer<String>? _lineCompleter;
  Completer<void>? _disconnected;

  void _log(String s) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final ts =
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${t.millisecond.toString().padLeft(3, '0')}';
    log.add('[$ts] $s');
    if (log.length > 2000) log.removeRange(0, log.length - 2000);
    notifyListeners();
  }

  void clearLog() {
    log.clear();
    notifyListeners();
  }

  void _setStatus(String s) {
    status = s;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // 開始 / 停止
  // ------------------------------------------------------------------

  Future<void> start(TestMode m) async {
    if (running) await stop();
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      _log('藍牙未開啟');
      _setStatus('藍牙未開啟');
      return;
    }
    mode = m;
    round = 0;
    okCount = 0;
    failCount = 0;
    lastWho = null;
    lastRssi = null;
    _stopSignal = Completer<void>();
    final session = ++_session;
    _log('=== 開始 ${m.label} 測試，搜尋 ${m.targetName} ===');
    notifyListeners();
    _loop(m, session);
  }

  Future<void> stop() async {
    if (!running) return;
    mode = null;
    _session++;
    if (!_stopSignal.isCompleted) _stopSignal.complete();
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    await _disconnect();
    currentDevice = null;
    _log('=== 已停止 ===');
    _setStatus('已停止');
  }

  void _checkStop(int session) {
    if (session != _session) throw _Stopped();
  }

  /// 等待 future 完成；若中途按了停止就丟出 _Stopped
  Future<T> _orStop<T>(Future<T> f, int session) async {
    _checkStop(session);
    final stopped = _stopSignal.future.then<T>((_) => throw _Stopped());
    final r = await Future.any<T>([f, stopped]);
    _checkStop(session);
    return r;
  }

  // ------------------------------------------------------------------
  // 主流程：搜尋 → 連線 → $WHO → $RSSI → 斷線 → 等 10 秒 → 重來
  // ------------------------------------------------------------------

  Future<void> _loop(TestMode m, int session) async {
    try {
      while (true) {
        _checkStop(session);
        round++;
        bool ok = false;
        try {
          ok = await _oneRound(m, session);
        } on _Stopped {
          rethrow;
        } catch (e) {
          _log('錯誤: $e');
        }
        if (ok) {
          okCount++;
        } else {
          failCount++;
        }
        await _disconnect();
        currentDevice = null;
        notifyListeners();
        // 等 10 秒 (每秒更新倒數)
        for (var s = kWaitBeforeRescan.inSeconds; s > 0; s--) {
          _checkStop(session);
          _setStatus('等待 $s 秒後重新搜尋...');
          await Future.delayed(const Duration(seconds: 1));
        }
      }
    } on _Stopped {
      // 使用者停止，stop() 已處理收尾
    }
  }

  /// 執行一輪，成功 (收到 OK) 回傳 true
  Future<bool> _oneRound(TestMode m, int session) async {
    // 1. 搜尋
    _setStatus('第 $round 輪：搜尋 ${m.targetName} ...');
    final found = await _scanUntilFound(m.targetName, session);
    final name = deviceName(found);
    currentDevice = '$name (${found.device.remoteId.str})';
    _log('找到裝置: $currentDevice, 廣播 RSSI=${found.rssi}');

    // 2. 連線
    _setStatus('連線中: $name');
    if (!await _connect(found.device, session)) return false;

    // 3. 送 $WHO，等 GPS / GSV
    _setStatus('送出 \$WHO，等待回應...');
    final who = await _sendAndWait(
      kWhoCommand,
      (line) => kWhoReplies.any((k) => line.toUpperCase().contains(k)),
      session,
    );
    if (who == null) {
      _log('等待 \$WHO 回應逾時');
      return false;
    }
    lastWho = who.trim();
    _log('裝置回應: $lastWho');

    // 4. 讀連線 RSSI，送 $RSSI,xx，等 OK
    final int rssi;
    try {
      rssi = await _orStop(_device!.readRssi(), session);
    } on _Stopped {
      rethrow;
    } catch (e) {
      _log('讀取 RSSI 失敗: $e');
      return false;
    }
    lastRssi = rssi;
    _log('連線 RSSI = $rssi');
    _setStatus('送出 RSSI，等待 OK...');
    final ok = await _sendAndWait(
      rssiCommand(rssi),
      (line) => line.toUpperCase().contains(kOkReply),
      session,
    );
    if (ok == null) {
      _log('等待 OK 逾時');
      return false;
    }

    // 5. 收到 OK → 斷線 (由 _loop 執行)
    _log('收到 OK，本輪完成，斷線');
    return true;
  }

  /// 持續掃描直到找到名稱包含 target 的裝置
  Future<ScanResult> _scanUntilFound(String target, int session) async {
    final c = Completer<ScanResult>();
    final sub = FlutterBluePlus.onScanResults.listen((list) {
      if (c.isCompleted) return;
      final hits = list.where((r) => deviceName(r).contains(target)).toList()
        ..sort((a, b) => b.rssi.compareTo(a.rssi));
      if (hits.isNotEmpty) c.complete(hits.first);
    });
    try {
      // 掃描逾時就重新開始掃描，直到找到或停止
      while (!c.isCompleted) {
        _checkStop(session);
        try {
          await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
        } catch (e) {
          _log('掃描失敗: $e');
          await _orStop(Future.delayed(const Duration(seconds: 2)), session);
          continue;
        }
        await _orStop(
          Future.any([c.future, FlutterBluePlus.isScanning.where((s) => !s).first]),
          session,
        );
      }
      return await c.future;
    } finally {
      await sub.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }

  Future<bool> _connect(BluetoothDevice d, int session) async {
    _device = d;
    try {
      await _orStop(d.connect(timeout: kConnectTimeout, autoConnect: false), session);
      _disconnected = Completer<void>();
      await _connSub?.cancel();
      _connSub = d.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected &&
            _disconnected != null &&
            !_disconnected!.isCompleted) {
          _disconnected!.complete();
        }
      });
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await d.requestMtu(247);
        } catch (_) {}
      }
      final services = await _orStop(d.discoverServices(), session);
      final nus = services.where((s) => s.uuid == kNusService).firstOrNull;
      if (nus == null) {
        _log('找不到 NUS 服務');
        return false;
      }
      _rx = nus.characteristics.where((c) => c.uuid == kNusRx).firstOrNull;
      final tx = nus.characteristics.where((c) => c.uuid == kNusTx).firstOrNull;
      if (_rx == null || tx == null) {
        _log('NUS 特徵值不完整');
        return false;
      }
      _rxBuf = '';
      await _notifySub?.cancel();
      _notifySub = tx.onValueReceived.listen(_onData);
      d.cancelWhenDisconnected(_notifySub!);
      await _orStop(tx.setNotifyValue(true), session);
      _log('已連線，MTU=${d.mtuNow}');
      return true;
    } on _Stopped {
      rethrow;
    } catch (e) {
      _log('連線失敗: $e');
      return false;
    }
  }

  Future<void> _disconnect() async {
    _linePredicate = null;
    _lineCompleter = null;
    final d = _device;
    _device = null;
    _rx = null;
    await _notifySub?.cancel();
    _notifySub = null;
    await _connSub?.cancel();
    _connSub = null;
    if (d != null) {
      try {
        await d.disconnect();
        _log('已斷線');
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------
  // 收送資料
  // ------------------------------------------------------------------

  void _onData(List<int> data) {
    _rxBuf += utf8.decode(data, allowMalformed: true);
    while (true) {
      final i = _rxBuf.indexOf('\n');
      if (i < 0) break;
      final line = _rxBuf.substring(0, i).replaceAll('\r', '');
      _rxBuf = _rxBuf.substring(i + 1);
      _onLine(line);
    }
    // 沒有換行的回應：等待中的條件若已符合也算收到
    if (_rxBuf.isNotEmpty && _linePredicate != null && _linePredicate!(_rxBuf)) {
      final line = _rxBuf.replaceAll('\r', '');
      _rxBuf = '';
      _onLine(line);
    } else if (_rxBuf.length > 200) {
      _onLine(_rxBuf.replaceAll('\r', ''));
      _rxBuf = '';
    }
  }

  void _onLine(String line) {
    if (line.isEmpty) return;
    _log('RX: $line');
    final p = _linePredicate;
    final c = _lineCompleter;
    if (p != null && c != null && !c.isCompleted && p(line)) {
      _linePredicate = null;
      _lineCompleter = null;
      c.complete(line);
    }
  }

  /// 送出命令並等待符合條件的回應行；逾時或斷線回傳 null
  Future<String?> _sendAndWait(
      String payload, bool Function(String) match, int session) async {
    final rx = _rx;
    final d = _device;
    if (rx == null || d == null) return null;
    final c = Completer<String>();
    _linePredicate = match;
    _lineCompleter = c;
    try {
      final bytes = utf8.encode(payload);
      final noResp = rx.properties.writeWithoutResponse && !rx.properties.write;
      final chunk = (d.mtuNow - 3).clamp(20, 512);
      for (var i = 0; i < bytes.length; i += chunk) {
        final end = (i + chunk < bytes.length) ? i + chunk : bytes.length;
        await _orStop(rx.write(bytes.sublist(i, end), withoutResponse: noResp), session);
      }
      _log('TX: ${payload.replaceAll('\r', '\\r').replaceAll('\n', '\\n')}');
      final disc = _disconnected?.future.then<String?>((_) => null) ??
          Completer<String?>().future;
      final r = await _orStop(
        Future.any<String?>([
          c.future,
          disc,
          Future.delayed(kReplyTimeout, () => null),
        ]),
        session,
      );
      if (r == null && (_disconnected?.isCompleted ?? false)) _log('連線中斷');
      return r;
    } on _Stopped {
      rethrow;
    } catch (e) {
      _log('傳送失敗: $e');
      return null;
    } finally {
      if (identical(_lineCompleter, c)) {
        _linePredicate = null;
        _lineCompleter = null;
      }
    }
  }

  @override
  void dispose() {
    _session++;
    if (!_stopSignal.isCompleted) _stopSignal.complete();
    _notifySub?.cancel();
    _connSub?.cancel();
    super.dispose();
  }
}
