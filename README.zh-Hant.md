# 魔法公主修改器 · Magical Princess Trainer (macOS)

[English](README.md) | [简体中文](README.zh-Hans.md) | **繁體中文**

Steam 版《Magical Princess》(魔法公主) macOS 獨立修改器 App。擁有自己的 Dock 圖示和視窗——沒有終端、沒有腳本。即時顯示/修改/鎖定遊戲數值。

![platform](https://img.shields.io/badge/platform-macOS%20arm64-blue) ![game](https://img.shields.io/badge/game-Steam%20v1.3.0-green)

> **僅限 macOS —— Apple Silicon（M1/M2/M3/M4，arm64），支援 M 系列晶片。這不是 Windows 修改器。**

## 功能

- **獨立 App**：原生視窗（縮小/放大/關閉紅綠燈三鍵齊全）、Dock 圖示、Cmd-Tab 切換
- **37 項數值** 分區即時顯示：資源 / 狀態 / 善惡 / 體力 / 智力 / 魅力 / 感受 / 等級 / 經驗
- 直接編輯數值（Enter 生效），勾選「鎖」凍結數值（遊戲內服務每 0.25 秒強制回寫）
- 快捷按鈕：行動力回滿、壓力清零、**+100 技能點**
- 「置頂」開關：讓視窗浮在其他應用之上
- **多語言介面**：繁體 / 简体 / English —— 自動匹配系統語言，標題列一鍵切換（自動記憶）
- 欄位偏移執行時從 IL2CPP 元數據動態解析，**抗遊戲小版本更新**
- 零設定：自動定位 Steam 遊戲（含自訂庫位置）、首次自動補簽名、自動注入並幫你啟動遊戲

## 系統需求

- Apple Silicon Mac（M1/M2/M3/M4，遊戲本體為 arm64）
- macOS 12 Monterey 或更高
- Steam 版 Magical Princess（已在 v1.3.0 上實測）

## 使用方法

1. 下載 Release 壓縮包，把 `MagicalPrincessTrainer.app` 解壓到任意位置
2. 雙擊執行
   - **首次打開（macOS 安全阻擋，一次性操作，因 App 為 ad-hoc 簽名/未公證）：**
     1. 如彈出「macOS 無法驗證此 App 是否含有惡意軟體」→ 點「好」——**不要點「移到垃圾桶」**（App 原地保留，也不要刪除它）
     2. 打開「系統設定 → 隱私權與安全性」，滑到最下方「安全性」
     3. 會看到「已阻擋使用 MagicalPrincessTrainer.app」→ 點「仍要打開」
     4. 在確認視窗再點「打開」（可能需輸入密碼或 Touch ID）
     5. 一次放行永久有效，之後雙擊即可正常打開
   -（部分系統版本可直接 右鍵 App →「打開」→「打開」，無需進設定）
   - 首次執行自動為遊戲補 ad-hoc 簽名（需遊戲處於退出狀態，可逆，不影響 Steam）
3. App 會自動注入修改器服務並啟動遊戲，進入存檔後即可讀寫數值
4. Steam 更新遊戲後：重啟修改器 App 即可（自動重新補簽）

**提示**：請以視窗模式遊玩——macOS 不允許其他 App 的視窗覆蓋全螢幕遊戲。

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

## 免責聲明

僅供單機遊戲學習與研究使用，請勿用於任何連線/排行榜場景。使用本工具造成的存檔損壞自行負責（建議修改前備份存檔）。
