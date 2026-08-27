# 开发与维护流程 (DEVELOPMENT)

本文档保存 Magical Princess Trainer 的架构、构建、发布流程与历史坑记录，供维护者（未来的你）查阅。用户文档见 [README.md](README.md)。

## 架构

```
┌─────────────────────────────────────────────────────────────┐
│ MagicalPrincessTrainer.app  (独立 UI 进程, app/trainer_app.mm)│
│  · 找游戏 (libraryfolders.vdf 多库)                           │
│  · 缺 entitlements → codesign ad-hoc 补签 (仅首次)            │
│  · NSTask + DYLD_INSERT_LIBRARIES 启动游戏                    │
└──────────────┬──────────────────────────────▲───────────────┘
               │ 注入                          │ Unix socket
               │ (服务 dylib 在 App Resources) │ /tmp/MagicalPrincessTrainer.<uid>.sock
               v                              │ (行文本协议, 每连接一线程, 客户端 2s 超时)
┌─────────────────────────────────────────────────────────────┐
│ 游戏进程  ← MagicalPrincessTrainer.dylib  (trainer.mm, 无 UI) │
│  · il2cpp_* C-API 解析 (domain_assembly_open → image → class)│
│  · 注册表裸读兜底 (VA 仅 1.3.0, assembly+0x00=image)          │
│  · 一切 IL2CPP/裸内存操作只在游戏主线程 (NSTimer pump 0.25s)  │
│  · socket 线程只搬共享状态块, 绝不碰 IL2CPP                    │
└─────────────────────────────────────────────────────────────┘
```

**核心设计取舍**：为什么不是纯外挂进程 (task_for_pid) 读写？跨进程无法调用 `il2cpp_*` API，得硬逆向 Unity 6 内部 `Il2CppClass`/`FieldInfo` 布局，脆且易崩。进程内服务 + socket IPC 让 UI 独立性和内存访问稳定性兼得。

## 目录结构

```
trainer.mm            游戏内服务: 解析 + 裸内存读写 + socket 服务 (行文本协议见文件头注释)
app/trainer_app.mm    独立 App: UI (三语) + 游戏管理 + socket 客户端
app/Info.plist        App 包配置 (版本号在这里改)
app/entitlements.plist 游戏补签用的 entitlements (get-task-allow 等 5 项)
build.sh              一键编译 + 组装 dist/MagicalPrincessTrainer.app + ad-hoc 签名
```

## 构建

```bash
./build.sh        # 需要 Xcode CLT; 产物 dist/MagicalPrincessTrainer.app (自动 ad-hoc 签名)
```

## 发布 checklist

1. 改 `app/Info.plist` 的 `CFBundleShortVersionString`
2. `./build.sh`
3. 自测：
   - 启动 App → 状态行阶段提示流转正常 → 「已连接」
   - 改值/锁定/三个快捷按钮生效（看 trainer.log）
   - 多客户端：`printf "PING\n" | nc -U -w 2 /tmp/MagicalPrincessTrainer.501.sock` 应秒回 PONG
4. 打包（**必须** `--norsrc --noextattr`，否则 zip 带 __MACOSX 垃圾）：
   ```bash
   ditto -c -k --norsrc --noextattr --keepParent <暂存目录> MagicalPrincessTrainer-macOS-arm64-vX.Y.Z.zip
   ```
5. 验证：解压到临时目录 → `codesign -v` 必须通过（zip 过程最常见死因就是签名损坏）
6. 更新 `RELEASE_NOTES.md`（三语，注意简繁别串行）→ `gh release create vX.Y.Z <zip> --title ... --notes-file RELEASE_NOTES.md`
7. 源码同步：`trainer.mm` / `app/*` / `build.sh` / `README*.md` 仓库与游戏目录 `trainer/dist/` 保持一致

## Socket 协议（行文本，\n 结尾）

| 命令 | 响应 | 说明 |
|------|------|------|
| `PING` | `PONG` | 活性检测 |
| `STATE` | `STATE <connected> <hasStatus> <nFields>` | 连接/存档状态 |
| `ALL` | `S <c> <s>` + `V <idx> <resolved> <value>`×N + `L <idx> <val>`×locked + [`P <on> <val> <actual>`] + `END` | 全量快照（0.4s 轮询）；P 行仅在加速 API 解析成功时出现 |
| `SET <idx> <value>` | `OK` | 写值（主线程下一 pump 应用） |
| `LOCK <idx> <0\|1> <value>` | `OK` | 冻结/解冻（服务端每 0.25s 回写冻结值） |
| `SPEED <0\|1> <value>` | `OK` | 加速：on=1 时 `Time.timeScale=value` 并每 0.25s 锁定回写；on=0 恢复 1.0；value clamp 到 [0.1, 10] |

字段 idx 顺序 = 两端 `defs()` 表顺序（37 项），**改表必须两端同步**。

加速实现：`il2cpp_domain_assembly_open(domain, "UnityEngine.CoreModule")`（旧版回退 `"UnityEngine"`）→ `UnityEngine.Time` → `class_get_method_from_name("set_timeScale"/"get_timeScale")` → 主线程 `il2cpp_runtime_invoke`。float 返回值取返回 `void*` 的低 4 字节（arm64 LE，invoker 把值写进 ret 变量本身）。注意：锁定开启时会覆盖游戏用 timeScale=0 做的暂停。

## 排障

- `trainer.log`（游戏目录）：服务侧全量日志（注入/解析/连接/每次 set/lock）。App 左上角「日志」按钮一键在 Finder 显示
- App 侧无日志文件，靠状态行阶段提示（定位中→补签中→启动中→等待服务→已连接）
- 游戏更新导致解析失败：服务会 abort 并写 log，**不会崩游戏**（安全失败）；C-API 主路径不吃版本，注册表 VA 兜底仅适配 1.3.0

## 历史坑（血泪记录，勿再踩）

1. **SIGSEGV @ 0x8044**：注册表元素是 `Il2CppAssembly*` 不是 `Il2CppImage*`；直接当 image 喂 `il2cpp_class_from_name` 会读 `+0x30` 拿到小整数 0x8004 再解引用崩掉。正确：`image = *(assembly+0)`（= `il2cpp_assembly_get_image` 的实现 `ldr x0,[x0]`）
2. **resolved 0/0 fields**：`__attribute__((constructor))` 先于静态 `std::vector` 自身构造运行，填充内容被空构造覆盖。静态 C++ 容器一律用 Meyers singleton 惰性初始化
3. **单客户端 socket 挂死**：服务 accept 一个就阻塞服务，第二个 App 实例 PING 永远等不到。改为每连接独立线程；客户端加 2s SO_RCVTIMEO 快速失败
4. **F6 热键无效**：MacBook 上 Fn 修饰也在 `DeviceIndependentFlagsMask` 里，一刀切判修饰键=0 会误拒 Fn+F6（独立 App 已改原生红绿灯，无此热键）
5. **Lock 截断成 "Lo…"**：`NSButtonTypeSwitch` 文字区域比想象窄，英文 "Lock" 需要 ≥54px 宽
6. **App Translocation**：用户下载后不挪动直接运行，macOS 会把 App 放进 `/private/var/.../AppTranslocation/` 随机路径。资源路径用 `NSBundle mainBundle` 解析不受影响，但 README 应引导用户先把 App 移到「应用程序」

## 未决问题（调查中）

- **App 偶发崩溃（v1.1.0 起即存在，非 1.2.0 引入）**：`-[TrainerApp applyAll:]` 主线程读 `self.window` 时 `objc_getProperty → objc_retain` 拿到垃圾指针（两次记录：2026-08-27 01:15 / 14:46，`.ips` 在 DiagnosticReports）。已排除：数组越界（二进制确认 `cmp #0x3f` 守卫在位）、ARC 提前释放 delegate（main 反汇编确认 release 在 `[app run]` 之后）、服务端数据畸形（协议解析全部有界）。`_window` 在 `self+0x288`，是 640 字节 C 数组区之后的第一个指针 ivar，两次崩溃精确命中同一槽位 → 疑似写越界/UAF 写。ASan 浸泡 5 分钟未复现（需要真实使用强度）。下一步：lldb 对 `_window` 下写 watchpoint（脚本 `/tmp/mpt-asan/watch.lldb`，注意 self+0x288 是 v1.1.2 布局，新版本需重算偏移）+ 高强度 UI 压力复现。
