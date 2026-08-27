//
//  Magical Princess 修改器 · 游戏内服务 dylib (无 UI)
//  Unity 6 IL2CPP / macOS arm64 (Apple Silicon)
//
//  机制:
//  1. DYLD_INSERT_LIBRARIES 注入 (独立 App 自动补签 + 注入启动)
//  2. dlsym 解析 GameAssembly.dylib 导出的 il2cpp_* API
//  3. 路径全部运行时自发现 (_NSGetExecutablePath), 无硬编码用户路径
//  4. image 定位: 首选 il2cpp_domain_assembly_open (纯 C API, 版本无关),
//     回退: 裸读程序集注册表 (VA 硬编码, 仅适配 1.3.0) → assembly+0x00 = image
//  5. MyData 单例 = 父类 PersistentSingletonMonoBehaviour<MyData> 静态字段 "instance"
//  6. 字段偏移运行时动态解析, 之后全部裸内存读写
//  7. 全部 IL2CPP/内存操作只在游戏主线程执行 (NSTimer on main runloop, 已验证零崩溃);
//     Unix socket 线程仅搬运共享状态块, 不碰 IL2CPP
//
//  协议 (Unix domain socket, 行文本):
//    PING            → PONG
//    STATE           → STATE <connected> <hasStatus> <nFields>
//    ALL             → V <idx> <resolved> <value> × N, L <idx> <val> × locked,
//                      [P <on> <val> <actual> (支持加速时才有此行)], END
//    SET <i> <v>     → OK        (主线程下一次 pump 时写入)
//    LOCK <i> <0|1> <v> → OK     (on=1 时以 v 冻结, 主线程每 0.25s 回写)
//    SPEED <0|1> <v> → OK        (on=1 时 Time.timeScale=v 并每 0.25s 锁定回写;
//                                 on=0 时恢复 1.0; v  clamp 到 [0.1, 10])
//

#import <AppKit/AppKit.h>   // NSApp/NSWindow 仅用于启动就绪检测; 本 dylib 不创建任何 UI
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <unistd.h>
#include <limits.h>
#include <math.h>
#include <string.h>
#include <string>
#include <vector>
#include <sys/socket.h>
#include <sys/un.h>
#include <os/lock.h>

// ---------------- IL2CPP 类型与 API ----------------
typedef struct Il2CppDomain   Il2CppDomain;
typedef struct Il2CppAssembly Il2CppAssembly;
typedef struct Il2CppImage    Il2CppImage;
typedef struct Il2CppClass    Il2CppClass;
typedef struct FieldInfo      FieldInfo;
typedef struct MethodInfo     MethodInfo;
typedef struct Il2CppException Il2CppException;

static Il2CppDomain*         (*api_domain_get)(void);
static const Il2CppAssembly* (*api_domain_assembly_open)(Il2CppDomain*, const char*);
static const Il2CppImage*    (*api_assembly_get_image)(const Il2CppAssembly*);
static Il2CppClass*          (*api_class_from_name)(const Il2CppImage*, const char*, const char*);
static Il2CppClass*          (*api_class_get_parent)(Il2CppClass*);
static FieldInfo*            (*api_class_get_field_from_name)(Il2CppClass*, const char*);
static size_t                (*api_field_get_offset)(const FieldInfo*);
static void                  (*api_field_static_get_value)(const FieldInfo*, void*);
static void                  (*api_thread_attach)(Il2CppDomain*);
// 加速功能专用 (Time.timeScale icall); 解析失败只影响加速, 不拖垮核心功能
static const MethodInfo*     (*api_class_get_method_from_name)(Il2CppClass*, const char*, int);
static void*                 (*api_runtime_invoke)(const MethodInfo*, void*, void**, Il2CppException**);

// ---------------- 路径自发现 ----------------
#include <mach-o/dyld.h>
static char g_gameRoot[PATH_MAX]     = {0};
static char g_gameAssembly[PATH_MAX] = {0};
static char g_logPath[PATH_MAX]      = "/tmp/MagicalPrincessTrainer.log";

static bool discover_paths() {
    char buf[PATH_MAX];
    uint32_t sz = sizeof(buf);
    if (_NSGetExecutablePath(buf, &sz) != 0) return false;
    char* cut = strstr(buf, "/Contents/MacOS/");
    if (!cut) return false;
    *cut = 0;
    char* slash = strrchr(buf, '/');
    if (!slash) return false;
    size_t rootLen = (size_t)(slash - buf);
    snprintf(g_gameRoot, sizeof(g_gameRoot), "%.*s", (int)rootLen, buf);
    snprintf(g_gameAssembly, sizeof(g_gameAssembly), "%s/Contents/Frameworks/GameAssembly.dylib", buf);
    snprintf(g_logPath, sizeof(g_logPath), "%.*s/trainer.log", (int)rootLen, buf);
    return true;
}

// ---------------- 程序集注册表 (fallback, 纯内存读) ----------------
// 元素 = Il2CppAssembly*: +0x00 = image, +0x18 = 程序集名 (游戏 1.3.0)
#define IL2CPP_REGISTRY_BEGIN_VA 0x48540A8
#define IL2CPP_REGISTRY_END_VA   0x48540B0

static intptr_t game_assembly_slide() {
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; ++i) {
        const char* name = _dyld_get_image_name(i);
        if (name && strstr(name, "GameAssembly.dylib"))
            return _dyld_get_image_vmaddr_slide(i);
    }
    return 0;
}

static const Il2CppAssembly* find_assembly_in_registry(intptr_t slide, const char* match, int* outCount) {
    if (!slide) return nullptr;
    void* const* begin = *(void***)(slide + IL2CPP_REGISTRY_BEGIN_VA);
    void* const* end   = *(void***)(slide + IL2CPP_REGISTRY_END_VA);
    if (!begin || !end || end <= begin) return nullptr;
    size_t count = end - begin;
    if (count > 1000) return nullptr;
    if (outCount) *outCount = (int)count;
    for (size_t i = 0; i < count; ++i) {
        void* asmbl = begin[i];
        if (!asmbl) continue;
        const char* nm = *(char**)((char*)asmbl + 0x18);
        if (nm && strstr(nm, match)) return (const Il2CppAssembly*)asmbl;
    }
    return nullptr;
}

static bool image_name_matches(const Il2CppImage* image, const char* match) {
    if (!image) return false;
    const char* nm = *(char* const*)image;
    return nm && strstr(nm, match) != nullptr;
}

static void tlog(NSString* msg) {
    @autoreleasepool {
        NSString* path = [NSString stringWithUTF8String:g_logPath];
        NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            [[NSData data] writeToFile:path atomically:NO];
            fh = [NSFileHandle fileHandleForWritingAtPath:path];
        }
        [fh seekToEndOfFile];
        NSString* line = [NSString stringWithFormat:@"[%@] %@\n",
                          [NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle], msg];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

// ---------------- 字段定义 (顺序即协议中的 idx, 与 App 端保持一致) ----------------
struct FieldDef { NSString* label; const char* name; NSString* category; };

static const std::vector<FieldDef>& defs() {
    static const std::vector<FieldDef> v = {
        {@"金钱",       "money",            @"资源"},
        {@"黑币",       "blackCoin",        @"资源"},
        {@"技能点",     "skillPoint",       @"资源"},
        {@"名声",       "reputation",       @"资源"},
        {@"父亲好感",   "fatherFavarite",   @"资源"},
        {@"行动力",     "activePower",      @"状态"},
        {@"行动力上限", "activePowerMax",   @"状态"},
        {@"压力",       "stress",           @"状态"},
        {@"善行",       "goodAction",       @"善恶"},
        {@"恶行",       "badAction",        @"善恶"},
        {@"善恶平衡",   "gbBalance",        @"善恶"},
        {@"筋力",       "phyKinryoku",      @"体力"},
        {@"生命",       "phySeimei",        @"体力"},
        {@"根性",       "phyKonjyo",        @"体力"},
        {@"敏捷",       "phyBinsho",        @"体力"},
        {@"文学",       "intBungaku",       @"智力"},
        {@"算术",       "intSanjyutsu",     @"智力"},
        {@"魔术",       "intMajyutsu",      @"智力"},
        {@"信仰",       "intShinkou",       @"智力"},
        {@"美貌",       "chaBibou",         @"魅力"},
        {@"社交",       "chaShakou",        @"魅力"},
        {@"礼仪",       "chaReigi",         @"魅力"},
        {@"道德",       "chaDoutoku",       @"魅力"},
        {@"想象",       "senSouzou",        @"感受"},
        {@"创作",       "senSousaku",       @"感受"},
        {@"音感",       "senOnkan",         @"感受"},
        {@"美感",       "senBikan",         @"感受"},
        {@"体力等级",   "levelPhysical",    @"等级"},
        {@"智力等级",   "levelIntelligence",@"等级"},
        {@"魅力等级",   "levelCharm",       @"等级"},
        {@"感受等级",   "levelSense",       @"等级"},
        {@"魔法等级",   "levelMagic",       @"等级"},
        {@"战斗等级",   "levelBattle",      @"等级"},
        {@"体力经验",   "valuePhysical",    @"经验"},
        {@"智力经验",   "valueIntelligence",@"经验"},
        {@"魅力经验",   "valueCharm",       @"经验"},
        {@"感受经验",   "valueSense",       @"经验"},
    };
    return v;
}

// ---------------- 解析后的运行时状态 ----------------
static volatile FieldInfo*   g_instanceField = nullptr;
static volatile size_t       g_statusOffset  = 0;
static volatile size_t       g_offsets[64]   = {};
static volatile bool         g_resolved[64]  = {};

// ---------------- 内存读写 (仅主线程) ----------------
static inline int32_t mem_read(void* obj, size_t off) { return obj ? *(int32_t*)((char*)obj + off) : 0; }
static inline void    mem_write(void* obj, size_t off, int32_t v) { if (obj) *(int32_t*)((char*)obj + off) = v; }

static void* current_instance() {
    if (!g_instanceField) return nullptr;
    void* inst = nullptr;
    api_field_static_get_value((FieldInfo*)g_instanceField, &inst);
    return inst;
}
static void* current_status(void* inst) {
    return inst ? *(void**)((char*)inst + g_statusOffset) : nullptr;
}

// ---------------- 共享状态 (主线程写, socket 线程只读) ----------------
struct SharedState {
    volatile int connected;
    volatile int hasStatus;
    volatile int32_t values[64];
    volatile uint8_t resolved[64];
};
static struct SharedState g_sh;

// 请求队列 (socket 线程写, 主线程 drain)
struct Req { int type; int idx; int on; int32_t val; float fval; };  // type: 1=SET 2=LOCK 3=SPEED
static struct Req g_reqs[32];
static int g_reqCount = 0;
static os_unfair_lock g_reqLock = OS_UNFAIR_LOCK_INIT;

static void post_req(int type, int idx, int on, int32_t val) {
    os_unfair_lock_lock(&g_reqLock);
    if (g_reqCount < 32) g_reqs[g_reqCount++] = {type, idx, on, val, 0.0f};
    os_unfair_lock_unlock(&g_reqLock);
}

static void post_speed_req(int on, float v) {
    os_unfair_lock_lock(&g_reqLock);
    if (g_reqCount < 32) g_reqs[g_reqCount++] = {3, 0, on, 0, v};
    os_unfair_lock_unlock(&g_reqLock);
}

// ---------------- 游戏加速 (Time.timeScale, 仅主线程调用) ----------------
static const MethodInfo* g_tsSet       = nullptr;
static const MethodInfo* g_tsGet       = nullptr;
static volatile int      g_speedOK     = 0;      // Time API 解析成功
static volatile int      g_speedOn     = 0;      // 加速锁定开关 (主线程独占写)
static volatile float    g_speedVal    = 1.0f;   // 目标倍率
static volatile float    g_speedActual = 1.0f;   // 游戏内实际值 (只读展示)

// runtime_invoke 对 ≤ 指针宽度的值类型返回: 值写在返回 void* 的低位 (arm64 LE 取低 4 字节)
static float ts_get() {
    if (!g_tsGet) return 1.0f;
    Il2CppException* exc = nullptr;
    void* ret = api_runtime_invoke(g_tsGet, nullptr, nullptr, &exc);
    if (exc) return 1.0f;
    float f = 1.0f;
    memcpy(&f, &ret, sizeof(float));
    return f;
}

static void ts_set(float v) {
    if (!g_tsSet) return;
    Il2CppException* exc = nullptr;
    void* params[1] = { &v };
    api_runtime_invoke(g_tsSet, nullptr, params, &exc);
}

// 锁表 (主线程独占)
static int32_t g_lockVal[64];
static uint8_t g_lockOn[64] = {};

// ---------------- 主线程 pump: 刷新状态 + drain 请求 + 应用锁 ----------------
static void start_pump() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer*) {
            void* inst   = current_instance();
            void* status = current_status(inst);
            g_sh.connected = inst != nullptr;
            g_sh.hasStatus = status != nullptr;

            // drain 请求
            os_unfair_lock_lock(&g_reqLock);
            int n = g_reqCount;
            struct Req tmp[32];
            memcpy(tmp, g_reqs, n * sizeof(struct Req));
            g_reqCount = 0;
            os_unfair_lock_unlock(&g_reqLock);

            for (int i = 0; i < n; ++i) {
                struct Req r = tmp[i];
                if (r.type == 3) {   // SPEED: 与字段 idx 无关, 先拦截
                    if (!g_speedOK) continue;
                    float v = r.fval;
                    if (v < 0.1f) v = 0.1f;
                    if (v > 10.0f) v = 10.0f;
                    g_speedOn = r.on ? 1 : 0;
                    if (g_speedOn) {
                        g_speedVal = v;
                        ts_set(v);
                        g_speedActual = v;
                        tlog([NSString stringWithFormat:@"speed ON x%.3g", (double)v]);
                    } else {
                        ts_set(1.0f);
                        g_speedActual = 1.0f;
                        tlog(@"speed OFF (restored 1.0)");
                    }
                    continue;
                }
                if (r.idx < 0 || r.idx >= (int)defs().size() || !g_resolved[r.idx]) continue;
                if (r.type == 1) {
                    if (status) {
                        mem_write(status, g_offsets[r.idx], r.val);
                        tlog([NSString stringWithFormat:@"set %@ = %d", defs()[r.idx].label, r.val]);
                    }
                } else if (r.type == 2) {
                    g_lockOn[r.idx] = r.on ? 1 : 0;
                    if (r.on) {
                        g_lockVal[r.idx] = r.val;
                        tlog([NSString stringWithFormat:@"lock %@ = %d", defs()[r.idx].label, r.val]);
                    } else {
                        tlog([NSString stringWithFormat:@"unlock %@", defs()[r.idx].label]);
                    }
                }
            }

            // 应用锁 + 刷新共享数值
            for (size_t i = 0; i < defs().size(); ++i) {
                if (status && g_lockOn[i] && g_resolved[i])
                    mem_write(status, g_offsets[i], g_lockVal[i]);
                g_sh.resolved[i] = g_resolved[i] ? 1 : 0;
                g_sh.values[i]   = (status && g_resolved[i]) ? mem_read(status, g_offsets[i]) : 0;
            }

            // 加速锁定回写: 游戏过场/暂停可能把 timeScale 改回去, 每 tick 纠偏
            if (g_speedOK && g_speedOn) {
                float cur = ts_get();
                if (fabsf(cur - g_speedVal) > 0.001f) { ts_set(g_speedVal); cur = g_speedVal; }
                g_speedActual = cur;
            }
        }];
    });
}

// ---------------- socket 服务端 ----------------
static void write_all(int c, const std::string& s) {
    const char* p = s.data();
    size_t n = s.size();
    while (n) {
        ssize_t w = write(c, p, n);
        if (w <= 0) return;
        p += w; n -= (size_t)w;
    }
}

static void handle_cmd(int c, const std::string& line) {
    if (line == "PING") { write_all(c, "PONG\n"); return; }
    if (line == "STATE") {
        char b[96];
        snprintf(b, sizeof(b), "STATE %d %d %zu\n", g_sh.connected, g_sh.hasStatus, defs().size());
        write_all(c, b);
        return;
    }
    if (line == "ALL") {
        std::string out;
        char b[96];
        snprintf(b, sizeof(b), "S %d %d\n", g_sh.connected, g_sh.hasStatus);
        out += b;
        for (size_t i = 0; i < defs().size(); ++i) {
            snprintf(b, sizeof(b), "V %zu %d %d\n", i, g_sh.resolved[i] ? 1 : 0, g_sh.values[i]);
            out += b;
        }
        for (size_t i = 0; i < defs().size(); ++i) {
            if (g_lockOn[i]) {
                snprintf(b, sizeof(b), "L %zu %d\n", i, g_lockVal[i]);
                out += b;
            }
        }
        if (g_speedOK) {
            snprintf(b, sizeof(b), "P %d %.6g %.6g\n", g_speedOn,
                     (double)g_speedVal, (double)g_speedActual);
            out += b;
        }
        out += "END\n";
        write_all(c, out);
        return;
    }
    int idx, on, val;
    if (sscanf(line.c_str(), "SET %d %d", &idx, &val) == 2) {
        post_req(1, idx, 0, val);
        write_all(c, "OK\n");
        return;
    }
    if (sscanf(line.c_str(), "LOCK %d %d %d", &idx, &on, &val) == 3) {
        post_req(2, idx, on, val);
        write_all(c, "OK\n");
        return;
    }
    double sval;
    if (sscanf(line.c_str(), "SPEED %d %lf", &on, &sval) == 2) {
        post_speed_req(on, (float)sval);
        write_all(c, "OK\n");
        return;
    }
    write_all(c, "ERR\n");
}

static void serve_client(int c) {
    char buf[256];
    std::string acc;
    for (;;) {
        ssize_t r = read(c, buf, sizeof(buf));
        if (r <= 0) return;
        acc.append(buf, (size_t)r);
        size_t nl;
        while ((nl = acc.find('\n')) != std::string::npos) {
            std::string line = acc.substr(0, nl);
            acc.erase(0, nl + 1);
            if (!line.empty() && line.back() == '\r') line.pop_back();
            handle_cmd(c, line);
        }
    }
}

// 每个连接独立线程 (多客户端): 避免某个 App 实例独占服务导致其他实例 PING 挂死
static void* serve_client_thread(void* arg) {
    int c = *(int*)arg;
    free(arg);
    serve_client(c);
    close(c);
    tlog(@"app client disconnected");
    return nullptr;
}

static void* sock_server(void*) {
    char path[104];
    snprintf(path, sizeof(path), "/tmp/MagicalPrincessTrainer.%d.sock", getuid());
    unlink(path);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un addr = {};
    addr.sun_family = AF_UNIX;
    strlcpy(addr.sun_path, path, sizeof(addr.sun_path));
    if (bind(s, (struct sockaddr*)&addr, sizeof(addr)) != 0 || listen(s, 8) != 0) {
        tlog(@"socket bind/listen failed");
        return nullptr;
    }
    tlog([NSString stringWithFormat:@"socket server at %s", path]);
    for (;;) {
        int c = accept(s, nullptr, nullptr);
        if (c < 0) continue;
        int* pc = (int*)malloc(sizeof(int));
        *pc = c;
        pthread_t t;
        if (pthread_create(&t, nullptr, serve_client_thread, pc) == 0) {
            pthread_detach(t);
            tlog(@"app client connected");
        } else {
            close(c);
            free(pc);
        }
    }
}

// ---------------- 侦察线程 ----------------
static void* g_gaHandle;

static void* resolve_sym(const char* name) {
    if (!g_gaHandle && g_gameAssembly[0]) g_gaHandle = dlopen(g_gameAssembly, RTLD_NOW | RTLD_LOCAL);
    void* s = g_gaHandle ? dlsym(g_gaHandle, name) : nullptr;
    return s ? s : dlsym(RTLD_DEFAULT, name);
}

static bool resolve_api() {
    api_domain_get                 = (Il2CppDomain*(*)(void))                                   resolve_sym("il2cpp_domain_get");
    api_domain_assembly_open       = (const Il2CppAssembly*(*)(Il2CppDomain*, const char*))     resolve_sym("il2cpp_domain_assembly_open");
    api_assembly_get_image         = (const Il2CppImage*(*)(const Il2CppAssembly*))             resolve_sym("il2cpp_assembly_get_image");
    api_class_from_name            = (Il2CppClass*(*)(const Il2CppImage*, const char*, const char*)) resolve_sym("il2cpp_class_from_name");
    api_class_get_parent           = (Il2CppClass*(*)(Il2CppClass*))                            resolve_sym("il2cpp_class_get_parent");
    api_class_get_field_from_name  = (FieldInfo*(*)(Il2CppClass*, const char*))                 resolve_sym("il2cpp_class_get_field_from_name");
    api_field_get_offset           = (size_t(*)(const FieldInfo*))                              resolve_sym("il2cpp_field_get_offset");
    api_field_static_get_value     = (void(*)(const FieldInfo*, void*))                         resolve_sym("il2cpp_field_static_get_value");
    api_thread_attach              = (void(*)(Il2CppDomain*))                                   resolve_sym("il2cpp_thread_attach");
    // 加速专用, 非必需
    api_class_get_method_from_name = (const MethodInfo*(*)(Il2CppClass*, const char*, int))     resolve_sym("il2cpp_class_get_method_from_name");
    api_runtime_invoke             = (void*(*)(const MethodInfo*, void*, void**, Il2CppException**)) resolve_sym("il2cpp_runtime_invoke");
    return api_domain_get && api_domain_assembly_open && api_assembly_get_image &&
           api_class_from_name && api_class_get_parent && api_class_get_field_from_name &&
           api_field_get_offset && api_field_static_get_value && api_thread_attach;
}

static void* recon_thread(void*) {
    tlog(@"recon thread started");

    for (int i = 0; i < 400 && !resolve_api(); ++i) usleep(100000);
    if (!api_class_from_name) { tlog(@"IL2CPP symbols unresolved - abort"); return nullptr; }

    // 等游戏主窗口出现 (= il2cpp_init 完成; 纯 NSWindow 检查, 不碰 IL2CPP)
    __block BOOL windowUp = NO;
    for (int i = 0; !windowUp; ++i) {
        dispatch_sync(dispatch_get_main_queue(), ^{
            for (NSWindow* w in [NSApp windows]) {
                if ([w isKindOfClass:[NSPanel class]]) continue;
                if (!w.isVisible || w.frame.size.width < 800) continue;
                windowUp = YES;
                break;
            }
        });
        if (!windowUp) usleep(100000);
    }
    tlog(@"game window detected, settling 5s...");
    usleep(5000000);

    Il2CppDomain* domain = api_domain_get();
    if (!domain) { tlog(@"domain_get null post-init"); return nullptr; }
    api_thread_attach(domain);
    tlog([NSString stringWithFormat:@"thread attached (domain=%p)", (void*)domain]);

    const Il2CppImage* image = nullptr;
    const Il2CppAssembly* asmbl = api_domain_assembly_open(domain, "Assembly-CSharp");
    if (asmbl) image = api_assembly_get_image(asmbl);
    if (image_name_matches(image, "Assembly-CSharp")) {
        tlog([NSString stringWithFormat:@"image = %p (via C-API)", (void*)image]);
    } else {
        image = nullptr;
        tlog(@"C-API lookup failed, registry fallback");
        intptr_t slide = 0;
        for (int i = 0; i < 100 && !slide; ++i) { slide = game_assembly_slide(); usleep(100000); }
        int regCount = 0;
        asmbl = slide ? find_assembly_in_registry(slide, "Assembly-CSharp", &regCount) : nullptr;
        if (asmbl) image = api_assembly_get_image(asmbl);
        if (!image_name_matches(image, "Assembly-CSharp")) {
            tlog(@"image resolution failed on both paths - abort");
            return nullptr;
        }
        tlog([NSString stringWithFormat:@"image = %p (registry, %d assemblies)", (void*)image, regCount]);
    }

    Il2CppClass* myData = nullptr;
    Il2CppClass* statusClass = nullptr;
    FieldInfo* instField = nullptr;
    FieldInfo* statusField = nullptr;
    for (int i = 0; i < 300; ++i) {
        if (!myData)      myData      = api_class_from_name(image, "", "MyData");
        if (!statusClass) statusClass = api_class_from_name(image, "", "BasicStatusData");
        if (myData && !instField) {
            Il2CppClass* parent = api_class_get_parent(myData);
            instField = parent ? api_class_get_field_from_name(parent, "instance") : nullptr;
        }
        if (myData && !statusField) statusField = api_class_get_field_from_name(myData, "status");
        if (myData && statusClass && instField && statusField) break;
        usleep(100000);
    }
    if (!myData || !statusClass || !instField || !statusField) {
        tlog(@"class/field resolution failed");
        return nullptr;
    }
    g_instanceField = instField;
    g_statusOffset  = api_field_get_offset(statusField);

    int ok = 0;
    for (size_t i = 0; i < defs().size(); ++i) {
        FieldInfo* f = api_class_get_field_from_name(statusClass, defs()[i].name);
        if (f) { g_offsets[i] = api_field_get_offset(f); g_resolved[i] = true; ok++; }
        else   { tlog([NSString stringWithFormat:@"field missing: %s", defs()[i].name]); }
    }
    tlog([NSString stringWithFormat:@"resolved %d/%zu fields, statusOffset=0x%zx", ok, defs().size(), g_statusOffset]);

    // --- Time.timeScale (游戏加速): UnityEngine.Time 在引擎程序集, 不在 Assembly-CSharp ---
    // 本线程已 il2cpp_thread_attach, class_from_name 的类初始化安全
    if (api_class_get_method_from_name && api_runtime_invoke) {
        const char* timeAsms[] = { "UnityEngine.CoreModule", "UnityEngine" };  // 新→旧版本回退
        for (int a = 0; a < 2 && !g_tsSet; ++a) {
            const Il2CppAssembly* ta = api_domain_assembly_open(domain, timeAsms[a]);
            const Il2CppImage* ti = ta ? api_assembly_get_image(ta) : nullptr;
            if (!ti) continue;
            Il2CppClass* timeCls = api_class_from_name(ti, "UnityEngine", "Time");
            if (!timeCls) continue;
            g_tsSet = api_class_get_method_from_name(timeCls, "set_timeScale", 1);
            g_tsGet = api_class_get_method_from_name(timeCls, "get_timeScale", 0);
        }
        g_speedOK = g_tsSet ? 1 : 0;
        tlog([NSString stringWithFormat:@"timeScale api: set=%p get=%p → speed %@",
              (void*)g_tsSet, (void*)g_tsGet, g_speedOK ? @"READY" : @"UNAVAILABLE"]);
    } else {
        tlog(@"method/runtime_invoke unresolved - speed feature disabled");
    }

    start_pump();

    pthread_t st;
    if (pthread_create(&st, nullptr, sock_server, nullptr) == 0) pthread_detach(st);
    return nullptr;
}

__attribute__((constructor)) static void trainer_boot() {
    discover_paths();
    tlog(@"=== trainer service injected ===");
    pthread_t t;
    if (pthread_create(&t, nullptr, recon_thread, nullptr) == 0) pthread_detach(t);
}
