# 夢幻魔法公主修改器 · Magical Princess Trainer (macOS)

[English](README.md) | [简体中文](README.zh-Hans.md) | **繁體中文**

Steam 版《Magical Princess》(夢幻魔法公主) macOS 獨立修改器 App。擁有自己的 Dock 圖示和視窗——沒有終端、沒有腳本。即時顯示/修改/鎖定遊戲數值。

![platform](https://img.shields.io/badge/platform-macOS%20arm64-blue) ![game](https://img.shields.io/badge/game-Steam%20v1.3.0-green)

<img src="images/ui-zh-Hant.png" width="360" alt="夢幻魔法公主修改器">

> **僅限 macOS —— Apple Silicon（M1/M2/M3/M4，arm64），支援 M 系列晶片。這不是 Windows 修改器。**

## 功能

- **獨立 App**：原生視窗（縮小/放大/關閉紅綠燈三鍵齊全）、Dock 圖示、Cmd-Tab 切換
- **37 項數值** 分區即時顯示：資源 / 狀態 / 善惡 / 體力 / 智力 / 魅力 / 感受 / 等級 / 經驗
- 直接編輯數值（Enter 生效），勾選「鎖」凍結數值（遊戲內服務每 0.25 秒強制回寫）
- 快捷按鈕：行動力回滿、壓力清零、**+100 技能點**
- **遊戲加速**：輸入倍率（0.1–10×）勾選「加速」—— 透過 `il2cpp_runtime_invoke` 鎖定 `Time.timeScale`，每 0.25 秒強制回寫（會覆蓋遊戲暫停）
- 「置頂」開關：讓視窗浮在其他應用之上
- **多語言介面**：繁體 / 简体 / English —— 自動匹配系統語言，標題列一鍵切換（自動記憶）
- 欄位偏移執行時從 IL2CPP 元數據動態解析，**抗遊戲小版本更新**
- 零設定：自動定位 Steam 遊戲（含自訂庫位置）、首次自動補簽名、自動注入並幫你啟動遊戲

## 系統需求

- Apple Silicon Mac（M1/M2/M3/M4，遊戲本體為 arm64）
- macOS 12 Monterey 或更高
- Steam 版 Magical Princess（已在 v1.3.0 上實測）

## 使用方法

1. **下載解壓**：下載 zip 並解壓，建議把 `MagicalPrincessTrainer.app` 移到「應用程式」資料夾（避免 macOS App Translocation 讓它跑在隨機隔離路徑）
2. **首次放行**（一次性）：雙擊 → 彈「無法驗證…」點「好」（**不要點「移到垃圾桶」**）→ 系統設定 → 隱私權與安全性 → 安全性 → 仍要打開 → 打開。一次放行永久有效
3. **自動就緒**：App 自動 定位遊戲（支援自訂 Steam 庫）→（首次）補簽(約30秒) → 啟動遊戲 → 等待服務(約15秒)，狀態行即時顯示每個階段，直到「已連接」
4. **修改數值**：進入存檔後，輸入框改值 Enter 生效；勾「鎖」凍結；快捷按鈕：行動力回滿 / 壓力清零 / +100 技能點；「置頂」控制視窗是否浮在最前
5. **視窗操作**：原生紅綠燈（最小化/放大/關閉），點 Dock 圖示喚回；頂欄「啟動遊戲」可隨時啟動/重連遊戲
6. **問題回報**：點視窗左上「日誌」→ 把 trainer.log 發到 GitHub Issues

（Steam 更新遊戲後：重啟修改器 App 即可，會自動重新補簽；請用視窗模式遊玩）

## 工作原理（簡述）

1. App 為遊戲補 `get-task-allow` 等 entitlements（僅首次），然後以 `DYLD_INSERT_LIBRARIES` 注入 App 套件內的微型服務 dylib 並啟動遊戲
2. 遊戲內服務透過 `il2cpp_*` C API 解析 `PersistentSingletonMonoBehaviour<MyData>.instance` → `MyData.status` → `BasicStatusData`（註冊表裸讀兜底），隨後**只在遊戲主執行緒**做純裸記憶體讀寫（從設計上杜絕崩潰）
3. App 與服務透過 Unix domain socket（`/tmp/MagicalPrincessTrainer.<uid>.sock`）通信：輪詢數值、寫入、鎖定
4. 欄位偏移按遊戲版本執行時動態解析，無硬編碼偏移

日誌在遊戲目錄下的 `trainer.log`，排查問題時請附上。

## 常見問題

- **trainer.log 在哪？** 點修改器視窗左上角的「日誌」按鈕，直接在 Finder 中顯示。手動：Finder → 前往 → 前往資料夾，輸入 `~/Library/Application Support/Steam/steamapps/common/Magical Princess/trainer.log`（自訂 Steam 庫：`<庫>/steamapps/common/Magical Princess/trainer.log`）
- **面板一直顯示「遊戲未運行」**：把 `trainer.log` 發到 Issues
- **Steam 校驗完整性後修改器失效**：正常，官方簽名被還原了，重啟修改器 App 即可
- **Gatekeeper 提示**：本專案開源，可自行編譯（見下）

## 自行編譯

```bash
cd trainer
./build.sh        # 產出 dist/MagicalPrincessTrainer.app
```

維護與發佈流程見 [DEVELOPMENT.md](DEVELOPMENT.md)。

## 免責聲明

僅供單機遊戲學習與研究使用，請勿用於任何連線/排行榜場景。使用本工具造成的存檔損壞自行負責（建議修改前備份存檔）。
