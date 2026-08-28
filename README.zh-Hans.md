# 梦幻魔法公主修改器 · Magical Princess Trainer (macOS)

[English](README.md) | **简体中文** | [繁體中文](README.zh-Hant.md)

Steam 版《Magical Princess》(梦幻魔法公主) macOS 独立修改器 App。拥有自己的 Dock 图标和窗口——没有终端、没有脚本。实时显示/修改/锁定游戏数值。

![platform](https://img.shields.io/badge/platform-macOS%20arm64-blue) ![game](https://img.shields.io/badge/game-Steam%20v1.3.0-green)

<img src="images/ui-zh-Hans.png" width="360" alt="梦幻魔法公主修改器">

> **仅限 macOS —— Apple Silicon（M1/M2/M3/M4，arm64），支援 M 系列芯片。这不是 Windows 修改器。**

## 功能

- **独立 App**：原生窗口（缩小/放大/关闭红绿灯三键齐全）、Dock 图标、Cmd-Tab 切换
- **37 项数值** 分区实时显示：资源 / 状态 / 善恶 / 体力 / 智力 / 魅力 / 感受 / 等级 / 经验
- 直接编辑数值（回车生效），勾选「锁」冻结数值（游戏内服务每 0.25 秒强制回写）
- 快捷按钮：行动力回满、压力清零、**+100 技能点**
- **游戏加速**：输入倍率（0.1–10×）勾选「加速」—— 通过 `il2cpp_runtime_invoke` 锁定 `Time.timeScale`，每 0.25 秒强制回写（会覆盖游戏暂停）
- 「置顶」开关：让窗口浮在其他应用之上
- **多语言界面**：简体 / 繁體 / English —— 自动匹配系统语言，标题栏一键切换（自动记忆）
- 字段偏移运行时从 IL2CPP 元数据动态解析，**抗游戏小版本更新**
- 零配置：自动定位 Steam 游戏（含自定义库位置）、首次自动补签名、自动注入并帮你启动游戏

## 系统要求

- Apple Silicon Mac（M1/M2/M3/M4，游戏本体为 arm64）
- macOS 12 Monterey 或更高
- Steam 版 Magical Princess（已在 v1.3.0 上实测）

## 使用方法

1. **下载解压**：下载 zip 并解压，建议把 `MagicalPrincessTrainer.app` 移到「应用程序」文件夹（避免 macOS App Translocation 让它跑在随机隔离路径）
2. **首次放行**（一次性）：双击 → 弹「无法验证…」点「好」（**不要点"移到废纸篓"**）→ 系统设置 → 隐私与安全性 → 安全性 → 仍要打开 → 打开。一次放行永久有效
3. **自动就绪**：App 自动 定位游戏（支持自定义 Steam 库）→（首次）补签(约30秒) → 启动游戏 → 等待服务(约15秒)，状态行实时显示每个阶段，直到「已连接」
4. **修改数值**：进入存档后，输入框改值回车生效；勾「锁」冻结；快捷按钮：行动力回满 / 压力清零 / +100 技能点；「置顶」控制窗口是否浮在最前
5. **窗口操作**：原生红绿灯（最小化/放大/关闭），点 Dock 图标唤回；顶栏「启动游戏」可随时启动/重连游戏
6. **问题反馈**：点窗口左上「日志」→ 把 trainer.log 发到 GitHub Issues

（Steam 更新游戏后：重启修改器 App 即可，会自动重新补签；请用窗口模式游玩）

## 工作原理（简述）

1. App 为游戏补 `get-task-allow` 等 entitlements（仅首次），然后以 `DYLD_INSERT_LIBRARIES` 注入 App 包内的微型服务 dylib 并启动游戏
2. 游戏内服务通过 `il2cpp_*` C API 解析 `PersistentSingletonMonoBehaviour<MyData>.instance` → `MyData.status` → `BasicStatusData`（注册表裸读兜底），随后**只在游戏主线程**做纯裸内存读写（从设计上杜绝崩溃）
3. App 与服务通过 Unix domain socket（`/tmp/MagicalPrincessTrainer.<uid>.sock`）通信：轮询数值、写入、锁定
4. 字段偏移按游戏版本运行时动态解析，无硬编码偏移

日志在游戏目录下的 `trainer.log`，排查问题时请附上。

## 常见问题

- **trainer.log 在哪？** 点修改器窗口左上角的「日志」按钮，直接在 Finder 中显示。手动：Finder → 前往 → 前往文件夹，输入 `~/Library/Application Support/Steam/steamapps/common/Magical Princess/trainer.log`（自定义 Steam 库：`<库>/steamapps/common/Magical Princess/trainer.log`）
- **面板一直显示"游戏未运行"**：把 `trainer.log` 发到 Issues
- **Steam 校验完整性后修改器失效**：正常，官方签名被还原了，重启修改器 App 即可
- **Gatekeeper 提示**：本项目开源，可自行编译（见下）

## 自行编译

```bash
cd trainer
./build.sh        # 产出 dist/MagicalPrincessTrainer.app
```

维护与发布流程见 [DEVELOPMENT.md](DEVELOPMENT.md)。

## 免责声明

仅供单机游戏学习与研究使用，请勿用于任何联机/排行榜场景。使用本工具造成的存档损坏自行负责（建议修改前备份存档）。
