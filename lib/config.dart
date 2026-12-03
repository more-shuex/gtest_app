// 測試設定：要改名稱、命令或時間，只要改這個檔案。

/// 兩種測試模式，各自要搜尋的裝置名稱 (名稱「包含」這個字串就算符合)
enum TestMode { gps, gsv }

extension TestModeInfo on TestMode {
  String get label => this == TestMode.gps ? 'GPS' : 'GSV';
  String get targetName => this == TestMode.gps ? 'TEST_B_GPS' : 'TEST_B_GSV';
}

/// 連線後送出的詢問命令
const String kWhoCommand = '\$WHO\r\n';

/// 回報 RSSI 的命令格式，例如 $RSSI,-46\r\n
String rssiCommand(int rssi) => '\$RSSI,$rssi\r\n';

/// $WHO 的回應中要找的字 (收到包含 GPS 或 GSV 的那一行就算回應)
const List<String> kWhoReplies = ['GPS', 'GSV'];

/// $RSSI 的回應中要找的字
const String kOkReply = 'OK';

/// 每輪完成 (或失敗) 斷線後，等多久再重新搜尋
const Duration kWaitBeforeRescan = Duration(seconds: 10);

/// 連線逾時
const Duration kConnectTimeout = Duration(seconds: 10);

/// 等待裝置回應的逾時
const Duration kReplyTimeout = Duration(seconds: 5);
