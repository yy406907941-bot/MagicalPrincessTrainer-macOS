# Magical Princess Trainer (macOS)

**English** | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md)

A standalone macOS app that serves as a memory trainer for the Steam version of **Magical Princess**. Its own Dock icon and window — no Terminal, no scripts. Live display / edit / freeze of game stats.

![platform](https://img.shields.io/badge/platform-macOS%20arm64-blue) ![game](https://img.shields.io/badge/game-Steam%20v1.3.0-green)

> **macOS only — Apple Silicon (M1/M2/M3/M4, arm64). This is NOT a Windows trainer.**

## Features

- **Standalone app**: native window with full traffic-light buttons (minimize / zoom / close), Dock icon, Cmd-Tab entry
- **37 stats** in 9 categorized sections: Resources / Status / Karma / Physical / Intellect / Charm / Sense / Levels / EXP
- Edit values directly (Enter to apply), check **Lock** to freeze a value (enforced every 0.25 s by the in-game service)
- Quick actions: **Refill AP**, **Clear Stress**, **+100 Skill Pt**
- **On Top** toggle: keep the window floating above other apps
- **Multilingual UI**: Simplified Chinese / Traditional Chinese / English — auto-detects macOS language, one-click cycle in the title bar (remembered)
- Field offsets resolved dynamically from IL2CPP metadata at runtime — **resilient to game updates**
- Zero-config: auto-locates the game (including custom Steam library folders), auto re-signs on first run, auto-injects and launches the game for you

## Requirements

- Apple Silicon Mac (M1/M2/M3/M4 — the game binary is arm64)
- macOS 12 Monterey or later
- Magical Princess on Steam (tested on v1.3.0)

## Usage

1. Download the Release zip and extract `MagicalPrincessTrainer.app` anywhere
2. Double-click it
   - **First launch (one-time macOS security gate, because the app is ad-hoc signed / not notarized):**
     1. If you see *"macOS cannot verify that this app is free from malware"* → click **OK** — do **NOT** click **Move to Trash** (the app stays where it is, don't delete it either)
     2. Open **System Settings → Privacy & Security** → scroll down to the **Security** section
     3. You'll see *"MagicalPrincessTrainer.app" was blocked from use* → click **Open Anyway**
     4. Confirm with **Open** in the dialog (may ask for your login password or Touch ID)
     5. Approved forever — from then on it opens with a plain double-click
   - (On some macOS versions, right-click → **Open** → **Open** works directly without the Settings detour)
   - First launch automatically re-signs the game ad-hoc (game must be quit; reversible via Steam file verification)
3. The app launches the game with the trainer service injected; load a save and edit away
4. After a Steam update: just relaunch the trainer app (it re-signs automatically)

**Tip:** play in windowed mode — macOS does not allow another app's window to overlay a fullscreen game.

## How it works (brief)

1. The app re-signs the game with `get-task-allow` & friends (one time), then spawns it with `DYLD_INSERT_LIBRARIES` pointing at a tiny service dylib inside the app bundle
2. The in-game service resolves `PersistentSingletonMonoBehaviour<MyData>.instance` → `MyData.status` → `BasicStatusData` via the `il2cpp_*` C API (raw registry scan as fallback), then performs pure raw-memory reads/writes **on the game's main thread only** (crash-free by design)
3. The app talks to the service over a Unix domain socket (`/tmp/MagicalPrincessTrainer.<uid>.sock`): poll values, set, lock
4. Field offsets are resolved dynamically per game build — no hardcoded offsets

Logs: `trainer.log` in the game folder — attach it when reporting issues.

## FAQ

- **Where is `trainer.log`?** Click the **Log** button (top-left of the trainer window) — it reveals the file in Finder. Manually: Finder → Go → Go to Folder → `~/Library/Application Support/Steam/steamapps/common/Magical Princess/trainer.log` (custom Steam library: `<library>/steamapps/common/Magical Princess/trainer.log`)
- **Panel shows "game not running" forever**: send `trainer.log` to Issues
- **Trainer stops working after Steam "verify integrity"**: expected — the stock signature was restored, just relaunch the trainer app
- **Gatekeeper warning**: the project is open source; you can also build it yourself (below)

## Build from source

```bash
cd trainer
./build.sh        # produces dist/MagicalPrincessTrainer.app
```

## Disclaimer

For offline single-player research and learning only. Do not use in any online/leaderboard context. Back up your saves before editing; use at your own risk.
