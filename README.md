# GPS / GSV 自動連線測試 APP (Flutter, Android + iOS)

透過 Nordic UART Service (6E400001-B5A3-F393-E0A9-E50E24DCCA9E) 自動測試 TEST_B_GPS / TEST_B_GSV 裝置。

## 操作
- **GPS**：反覆搜尋名稱包含 `TEST_B_GPS` 的裝置
- **GSV**：反覆搜尋名稱包含 `TEST_B_GSV` 的裝置
- **停止**：中斷搜尋/連線，結束測試

## 每一輪流程
1. 持續掃描，找到符合名稱的裝置 (多台時選訊號最強的)
2. 自動連線，訂閱 TX (6E400003) notify，資料寫入 RX (6E400002)
3. 送出 `$WHO\r\n`，等待包含 `GPS` 或 `GSV` 的回應，並以大字顯示
4. 讀取連線 RSSI，送出 `$RSSI,-46\r\n` (數值為實際 RSSI)，等待 `OK`
5. 收到 OK 後斷線，倒數 10 秒再重新搜尋
6. 一直重複直到按「停止」

任何一步失敗 (連線失敗、回應逾時 5 秒、斷線) 會記為失敗，斷線後一樣等 10 秒再重來。
畫面顯示目前狀態、裝置、WHO 回應、RSSI、輪數 / 成功 / 失敗次數，下方黑框為完整記錄 (TX 藍色、RX 綠色)。

## 修改設定
`lib/config.dart`：裝置名稱、命令、回應關鍵字、等待時間 (10 秒)、逾時時間。

## 建置
需要 Flutter 3.22 以上 (已用 Flutter 3.27.1 `flutter analyze` 驗證無錯誤)。
```
flutter pub get
flutter run            # 接上手機
flutter build apk      # Android
flutter build ios      # iOS (需 macOS + Xcode，並在 Xcode 設定簽章)
```

## 產生 APK
- 本機：`flutter build apk --release`，輸出在 `build/app/outputs/flutter-apk/app-release.apk` (debug key 簽章，可直接安裝)
- GitHub：把專案推到 GitHub，`.github/workflows/build-apk.yml` 會自動建置，在 Actions 頁面的該次執行下方 Artifacts 下載 `gps_gsv_app-apk`
