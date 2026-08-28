//
//  Magical Princess Trainer — 独立 App (UI + 游戏管理 + socket 客户端)
//  macOS arm64 / AppKit / 无 storyboard
//
//  职责:
//  1. 启动时自动定位 Steam 游戏 (含自定义库), 缺 entitlements 则 ad-hoc 补签,
//     以 DYLD_INSERT_LIBRARIES 注入服务 dylib 并启动游戏
//  2. 通过 Unix socket (/tmp/MagicalPrincessTrainer.<uid>.sock) 读写游戏数值
//  3. 原生窗口 (红绿灯三键全可用) + 大字体分区网格 + 简/繁/EN 三语
//

#import <AppKit/AppKit.h>
#include <stdint.h>
#include <unistd.h>
#include <string>
#include <vector>
#include <sys/socket.h>
#include <sys/un.h>

// ---------------- 多语言 ----------------
typedef NS_ENUM(NSInteger, TLang) { TLangHans = 0, TLangHant = 1, TLangEN = 2 };
static TLang g_lang = TLangHans;

static void lang_load() {
    NSUserDefaults* ud = [[NSUserDefaults alloc] initWithSuiteName:@"MagicalPrincessTrainer"];
    id o = [ud objectForKey:@"lang"];
    if (o) {
        NSInteger v = [o integerValue];
        if (v >= 0 && v <= 2) { g_lang = (TLang)v; return; }
    }
    for (NSString* lang in [NSLocale preferredLanguages]) {
        NSString* l = lang.lowercaseString;
        if ([l hasPrefix:@"zh"]) {
            g_lang = ([l containsString:@"hant"] || [l containsString:@"tw"] ||
                      [l containsString:@"hk"]    || [l containsString:@"mo"]) ? TLangHant : TLangHans;
            return;
        }
        if ([l hasPrefix:@"en"]) { g_lang = TLangEN; return; }
    }
    g_lang = TLangEN;
}

static void lang_save() {
    NSUserDefaults* ud = [[NSUserDefaults alloc] initWithSuiteName:@"MagicalPrincessTrainer"];
    [ud setInteger:g_lang forKey:@"lang"];
    [ud synchronize];
}

static NSString* L(NSString* key) {
    static NSDictionary* t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ t = @{
        // ---- 分区 ----
        @"资源": @[@"资源", @"資源", @"Resources"],
        @"状态": @[@"状态", @"狀態", @"Status"],
        @"善恶": @[@"善恶", @"善惡", @"Karma"],
        @"体力": @[@"体力", @"體力", @"Physical"],
        @"智力": @[@"智力", @"智力", @"Intellect"],
        @"魅力": @[@"魅力", @"魅力", @"Charm"],
        @"感受": @[@"感受", @"感受", @"Sense"],
        @"等级": @[@"等级", @"等級", @"Levels"],
        @"经验": @[@"经验", @"經驗", @"EXP"],
        // ---- 字段 ----
        @"金钱":       @[@"金钱",       @"金錢",       @"Money"],
        @"黑币":       @[@"黑币",       @"黑幣",       @"Dark Coin"],
        @"技能点":     @[@"技能点",     @"技能點",     @"Skill Pt"],
        @"名声":       @[@"名声",       @"名聲",       @"Fame"],
        @"父亲好感":   @[@"父亲好感",   @"父親好感",   @"Father Aff."],
        @"行动力":     @[@"行动力",     @"行動力",     @"AP"],
        @"行动力上限": @[@"行动力上限", @"行動力上限", @"Max AP"],
        @"压力":       @[@"压力",       @"壓力",       @"Stress"],
        @"善行":       @[@"善行",       @"善行",       @"Good"],
        @"恶行":       @[@"恶行",       @"惡行",       @"Evil"],
        @"善恶平衡":   @[@"善恶平衡",   @"善惡平衡",   @"Balance"],
        @"筋力":       @[@"筋力",       @"筋力",       @"Muscle"],
        @"生命":       @[@"生命",       @"生命",       @"Vitality"],
        @"根性":       @[@"根性",       @"根性",       @"Guts"],
        @"敏捷":       @[@"敏捷",       @"敏捷",       @"Agility"],
        @"文学":       @[@"文学",       @"文學",       @"Literature"],
        @"算术":       @[@"算术",       @"算術",       @"Math"],
        @"魔术":       @[@"魔术",       @"魔術",       @"Magic"],
        @"信仰":       @[@"信仰",       @"信仰",       @"Faith"],
        @"美貌":       @[@"美貌",       @"美貌",       @"Beauty"],
        @"社交":       @[@"社交",       @"社交",       @"Social"],
        @"礼仪":       @[@"礼仪",       @"禮儀",       @"Etiquette"],
        @"道德":       @[@"道德",       @"道德",       @"Morality"],
        @"想象":       @[@"想象",       @"想像",       @"Imagine"],
        @"创作":       @[@"创作",       @"創作",       @"Creation"],
        @"音感":       @[@"音感",       @"音感",       @"Music"],
        @"美感":       @[@"美感",       @"美感",       @"Art"],
        @"体力等级":   @[@"体力等级",   @"體力等級",   @"Phys Lv"],
        @"智力等级":   @[@"智力等级",   @"智力等級",   @"Int Lv"],
        @"魅力等级":   @[@"魅力等级",   @"魅力等級",   @"Charm Lv"],
        @"感受等级":   @[@"感受等级",   @"感受等級",   @"Sense Lv"],
        @"魔法等级":   @[@"魔法等级",   @"魔法等級",   @"Magic Lv"],
        @"战斗等级":   @[@"战斗等级",   @"戰鬥等級",   @"Battle Lv"],
        @"体力经验":   @[@"体力经验",   @"體力經驗",   @"Phys EXP"],
        @"智力经验":   @[@"智力经验",   @"智力經驗",   @"Int EXP"],
        @"魅力经验":   @[@"魅力经验",   @"魅力經驗",   @"Charm EXP"],
        @"感受经验":   @[@"感受经验",   @"感受經驗",   @"Sense EXP"],
        // ---- UI ----
        @"window_title": @[@"梦幻魔法公主修改器", @"夢幻魔法公主修改器", @"Magical Princess Trainer"],
        @"锁":         @[@"锁",         @"鎖",         @"Lock"],
        @"行动力回满": @[@"行动力回满", @"行動力回滿", @"Refill AP"],
        @"压力清零":   @[@"压力清零",   @"壓力清零",   @"Clear Stress"],
        @"addsp":      @[@"+100 技能点", @"+100 技能點", @"+100 Skill Pt"],
        @"置顶":       @[@"置顶",       @"置頂",       @"On Top"],
        @"速度":       @[@"速度",       @"速度",       @"Speed"],
        @"加速":       @[@"加速",       @"加速",       @"Boost"],
        @"speed_tip":  @[@"0.1–10×，勾「加速」生效并锁定（会覆盖游戏暂停）",
                          @"0.1–10×，勾「加速」生效並鎖定（會覆蓋遊戲暫停）",
                          @"0.1–10×, check Boost to lock (overrides pause)"],
        @"hint":       @[@"回车生效·「锁」冻结", @"回車生效·「鎖」凍結", @"Enter applies · Lock freezes"],
        @"st_conn":    @[@"状态：已连接", @"狀態：已連接", @"Status: connected"],
        @"st_wait":    @[@"状态：等待游戏启动…", @"狀態：等待遊戲啟動…", @"Status: waiting for game…"],
        @"st_save":    @[@"状态：游戏已启动，请先进入/读取存档",
                         @"狀態：遊戲已啟動，請先進入/讀取存檔",
                         @"Status: load a save to connect"],
        @"st_off":     @[@"状态：游戏未运行", @"狀態：遊戲未運行", @"Status: game not running"],
        // ---- 菜单 ----
        @"退出":   @[@"退出",   @"結束",   @"Quit"],
        @"最小化": @[@"最小化", @"最小化", @"Minimize"],
        @"关闭":   @[@"关闭",   @"關閉",   @"Close"],
        // ---- 弹窗 ----
        @"al_notfound_t": @[@"找不到游戏", @"找不到遊戲", @"Game not found"],
        @"al_notfound_m": @[@"未在任何 Steam 库中找到 Magical Princess，请先安装游戏。",
                            @"未在任何 Steam 庫中找到 Magical Princess，請先安裝遊戲。",
                            @"Magical Princess was not found in any Steam library. Please install it first."],
        @"al_resign_t":   @[@"需要退出游戏", @"需要退出遊戲", @"Quit required"],
        @"al_resign_m":   @[@"首次使用需要为游戏补签名，但游戏正在运行。是否退出游戏并继续？",
                            @"首次使用需要為遊戲補簽名，但遊戲正在運行。是否退出遊戲並繼續？",
                            @"First launch needs to re-sign the game, but it is running. Quit it and continue?"],
        @"al_relaunch_t": @[@"需要重启游戏", @"需要重啟遊戲", @"Relaunch required"],
        @"al_relaunch_m": @[@"游戏正在运行但未注入修改器。是否重启游戏并注入？",
                            @"遊戲正在運行但未注入修改器。是否重啟遊戲並注入？",
                            @"The game is running without the trainer injected. Relaunch it with the trainer?"],
        @"al_fail_t":     @[@"启动失败", @"啟動失敗", @"Launch failed"],
        @"btn_ok":        @[@"继续", @"繼續", @"Continue"],
        @"btn_cancel":    @[@"取消", @"取消", @"Cancel"],
        @"lang_tip":      @[@"切换语言 / Switch language", @"切換語言 / 切换语言 / Switch language", @"Switch language / 切换语言 / 切換語言"],
        @"ph_locating":   @[@"正在定位游戏…", @"正在定位遊戲…", @"Locating game…"],
        @"ph_resign":     @[@"首次运行：正在为游戏补签名，约需 30 秒…",
                            @"首次運行：正在為遊戲補簽名，約需 30 秒…",
                            @"First run: re-signing the game, ~30s…"],
        @"ph_launch":     @[@"正在启动游戏…", @"正在啟動遊戲…", @"Launching game…"],
        @"ph_boot":       @[@"游戏启动中，等待修改器服务就绪（约 15 秒）…",
                            @"遊戲啟動中，等待修改器服務就緒（約 15 秒）…",
                            @"Game booting, waiting for trainer service (~15s)…"],
        @"launch":        @[@"启动游戏", @"啟動遊戲", @"Launch"],
        @"log":           @[@"日志", @"日誌", @"Log"],
        @"log_tip":       @[@"在 Finder 中显示 trainer.log（反馈问题时请附上）",
                            @"在 Finder 中顯示 trainer.log（回報問題時請附上）",
                            @"Reveal trainer.log in Finder (attach it when reporting issues)"],
        @"log_none_t":    @[@"暂无日志", @"暫無日誌", @"No log yet"],
        @"log_none_m":    @[@"修改器服务还没运行过，暂无 trainer.log。",
                            @"修改器服務還沒運行過，暫無 trainer.log。",
                            @"The trainer service hasn't run yet, so there's no trainer.log."],
    }; });
    NSArray* a = t[key];
    return a ? a[g_lang] : key;
}

// ---------------- 字段定义 (顺序必须与 dylib 端一致, 即协议 idx) ----------------
struct FieldDef { NSString* label; NSString* category; };

static const std::vector<FieldDef>& defs() {
    static const std::vector<FieldDef> v = {
        {@"金钱", @"资源"}, {@"黑币", @"资源"}, {@"技能点", @"资源"}, {@"名声", @"资源"}, {@"父亲好感", @"资源"},
        {@"行动力", @"状态"}, {@"行动力上限", @"状态"}, {@"压力", @"状态"},
        {@"善行", @"善恶"}, {@"恶行", @"善恶"}, {@"善恶平衡", @"善恶"},
        {@"筋力", @"体力"}, {@"生命", @"体力"}, {@"根性", @"体力"}, {@"敏捷", @"体力"},
        {@"文学", @"智力"}, {@"算术", @"智力"}, {@"魔术", @"智力"}, {@"信仰", @"智力"},
        {@"美貌", @"魅力"}, {@"社交", @"魅力"}, {@"礼仪", @"魅力"}, {@"道德", @"魅力"},
        {@"想象", @"感受"}, {@"创作", @"感受"}, {@"音感", @"感受"}, {@"美感", @"感受"},
        {@"体力等级", @"等级"}, {@"智力等级", @"等级"}, {@"魅力等级", @"等级"},
        {@"感受等级", @"等级"}, {@"魔法等级", @"等级"}, {@"战斗等级", @"等级"},
        {@"体力经验", @"经验"}, {@"智力经验", @"经验"}, {@"魅力经验", @"经验"}, {@"感受经验", @"经验"},
    };
    return v;
}

static int idx_of(NSString* label) {
    for (size_t i = 0; i < defs().size(); ++i)
        if ([defs()[i].label isEqualToString:label]) return (int)i;
    return -1;
}

// ---------------- socket 客户端 (全部在 g_ioq 串行队列上调用) ----------------
static int g_sock = -1;
static dispatch_queue_t g_ioq;

static BOOL sock_ensure() {
    if (g_sock >= 0) return YES;
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    // 收发各 2s 超时: 服务端忙/异常时快速失败并下轮重试, 绝不挂死 UI 流程
    struct timeval tv = {2, 0};
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    struct sockaddr_un a = {};
    a.sun_family = AF_UNIX;
    snprintf(a.sun_path, sizeof(a.sun_path), "/tmp/MagicalPrincessTrainer.%d.sock", getuid());
    if (connect(s, (struct sockaddr*)&a, sizeof(a)) != 0) { close(s); return NO; }
    g_sock = s;
    return YES;
}

static void sock_drop() { if (g_sock >= 0) close(g_sock); g_sock = -1; }

// multi=YES: 读到 "END\n"; multi=NO: 读一行
static NSString* sock_cmd(NSString* cmd, BOOL multi) {
    if (!sock_ensure()) return nil;
    std::string out = cmd.UTF8String;
    out += "\n";
    if (write(g_sock, out.data(), out.size()) <= 0) { sock_drop(); return nil; }
    NSMutableString* acc = [NSMutableString new];
    char buf[1024];
    for (;;) {
        ssize_t r = read(g_sock, buf, sizeof(buf));
        if (r <= 0) { sock_drop(); return nil; }
        [acc appendString:[[NSString alloc] initWithBytes:buf length:(NSUInteger)r encoding:NSUTF8StringEncoding]];
        if (!multi && [acc containsString:@"\n"]) break;
        if (multi && [acc containsString:@"END\n"]) break;
        if (acc.length > 65536) break;
    }
    return acc;
}

// ---------------- 数据缓存 ----------------
@interface RowModel : NSObject
@property NSInteger index;
@property (weak, nonatomic) NSTextField* label;
@property (weak, nonatomic) NSTextField* input;
@property (weak, nonatomic) NSButton* lockBtn;
@end
@implementation RowModel @end

// ---------------- 主控制器 ----------------
@interface TrainerApp : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate> {
    // C 数组只能放 ivar 块 (@property 不支持数组类型)
    int32_t values[64];
    BOOL resolved[64];
    BOOL lockOn[64];
    int32_t lockVal[64];
    BOOL speedOK;      // 服务端支持加速 (ALL 里有 P 行)
    BOOL speedOn;      // 服务端加速锁定状态
}
@property (strong) NSWindow* window;
@property (strong) NSTextField* statusLine;
@property (strong) NSButton* langBtn;
@property (strong) NSButton* apBtn;
@property (strong) NSButton* stBtn;
@property (strong) NSButton* spBtn;
@property (strong) NSButton* topBtn;
@property (strong) NSTextField* speedLab;
@property (strong) NSTextField* speedField;
@property (strong) NSButton* speedBtn;
@property (strong) NSTextField* speedTip;
@property (strong) NSTextField* hintLabel;
@property (strong) NSMutableArray<RowModel*>* rows;
@property (strong) NSMutableArray<NSDictionary*>* sectionRefs;
@property (strong) NSScrollView* scroll;
@property (strong) NSView* doc;
@property int connected;   // 0=无连接 1=已连接游戏 2=游戏无存档
@property (copy) NSString* gameRoot;
@property (copy) NSString* phaseKey;   // 进行中的阶段 (L() 的 key), nil=无
@property (strong) NSButton* launchBtn;
@property (strong) NSButton* logBtn;
@end

@implementation TrainerApp

- (instancetype)init {
    self = [super init];
    self.rows = [NSMutableArray new];
    self.sectionRefs = [NSMutableArray new];
    return self;
}

// ============ UI 构建 ============

- (NSTextField*)makeLabel:(NSString*)text frame:(NSRect)f bold:(BOOL)bold size:(CGFloat)sz {
    NSTextField* l = [[NSTextField alloc] initWithFrame:f];
    l.stringValue = text;
    l.editable = NO; l.bezeled = NO; l.drawsBackground = NO; l.selectable = NO;
    l.font = bold ? [NSFont boldSystemFontOfSize:sz] : [NSFont systemFontOfSize:sz];
    l.textColor = [NSColor labelColor];
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

- (NSView*)makeFieldGroup:(NSInteger)idx frame:(NSRect)f {
    NSView* g = [[NSView alloc] initWithFrame:f];

    NSTextField* lab = [self makeLabel:L(defs()[idx].label) frame:NSMakeRect(0, 5, 92, 20) bold:NO size:13];
    [g addSubview:lab];

    NSTextField* input = [[NSTextField alloc] initWithFrame:NSMakeRect(98, 2, 96, 27)];
    input.tag = idx;
    input.delegate = self;
    input.alignment = NSTextAlignmentRight;
    input.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    input.enabled = NO;
    input.placeholderString = @"—";
    [g addSubview:input];

    // checkbox 图形 ~14px + 间距, "Lock" 10pt ~22px → 至少 44px, 给 54px 保险
    NSButton* lock = [[NSButton alloc] initWithFrame:NSMakeRect(200, 6, 54, 20)];
    [lock setButtonType:NSButtonTypeSwitch];
    lock.title = L(@"锁");
    lock.font = [NSFont systemFontOfSize:10];
    lock.tag = idx;
    lock.target = self; lock.action = @selector(toggleLock:);
    [g addSubview:lock];

    RowModel* rm = [RowModel new];
    rm.index = idx; rm.label = lab; rm.input = input; rm.lockBtn = lock;
    [self.rows addObject:rm];
    return g;
}

- (void)buildWindow {
    const CGFloat W = 560.0, margin = 16.0, gutter = 16.0;
    const CGFloat statusH = 24.0, headH = 32.0, rowH = 34.0, rowGap = 4.0, secGap = 12.0;
    const CGFloat barH = 90.0, pad = 10.0;   // 两行: 上排快捷按钮, 下排加速控制
    const CGFloat groupW = (W - 2 * margin - gutter) / 2;   // 254

    // 分区
    NSMutableArray<NSString*>* cats = [NSMutableArray new];
    NSMutableDictionary<NSString*, NSMutableArray<NSNumber*>*>* grouped = [NSMutableDictionary new];
    for (int i = 0; i < (int)defs().size(); ++i) {
        NSString* c = defs()[i].category;
        if (!grouped[c]) { grouped[c] = [NSMutableArray new]; [cats addObject:c]; }
        [grouped[c] addObject:@(i)];
    }

    // 文档高度
    CGFloat docH = pad;
    for (NSString* c in cats) {
        docH += headH;
        NSInteger rows = ((NSInteger)grouped[c].count + 1) / 2;
        docH += rows * rowH + (rows - 1) * rowGap + secGap;
    }

    NSScreen* screen = [NSScreen mainScreen];
    CGFloat maxH = screen ? screen.visibleFrame.size.height * 0.9 : 900;
    CGFloat winH = MIN(statusH + 4 + docH + barH, maxH);

    NSWindow* win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(140, 140, W, winH)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                  NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    win.title = L(@"window_title");
    win.minSize = NSMakeSize(W, 420);
    win.delegate = self;
    self.window = win;

    NSView* cv = win.contentView;

    // 顶部右侧: 语言切换按钮 (带边框 + 地球图标 + 悬停提示, 一眼可认出)
    self.langBtn = [[NSButton alloc] initWithFrame:NSMakeRect(W - margin - 64, winH - 37, 64, 26)];
    self.langBtn.bezelStyle = NSBezelStyleRounded;
    if ([NSImage respondsToSelector:@selector(imageWithSystemSymbolName:accessibilityDescription:)]) {
        self.langBtn.image = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
        self.langBtn.imagePosition = NSImageLeading;
    }
    self.langBtn.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    self.langBtn.title = [self langBtnTitle];
    self.langBtn.toolTip = L(@"lang_tip");
    self.langBtn.target = self; self.langBtn.action = @selector(switchLang);
    self.langBtn.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [cv addSubview:self.langBtn];

    // 顶部左侧: 「日志」按钮 (一键在 Finder 显示 trainer.log)
    self.logBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin, winH - 37, 64, 26)];
    self.logBtn.title = L(@"log");
    self.logBtn.bezelStyle = NSBezelStyleRounded;
    self.logBtn.font = [NSFont systemFontOfSize:12];
    self.logBtn.toolTip = L(@"log_tip");
    self.logBtn.target = self; self.logBtn.action = @selector(openLog);
    self.logBtn.autoresizingMask = NSViewMinYMargin;
    [cv addSubview:self.logBtn];

    // 「启动游戏」按钮: 游戏未开/掉线时一键拉起 (幂等: 已注入则无操作)
    self.launchBtn = [[NSButton alloc] initWithFrame:NSMakeRect(W - margin - 64 - 8 - 84, winH - 37, 84, 26)];
    self.launchBtn.title = L(@"launch");
    self.launchBtn.bezelStyle = NSBezelStyleRounded;
    self.launchBtn.font = [NSFont systemFontOfSize:12];
    self.launchBtn.target = self; self.launchBtn.action = @selector(relaunchGame);
    self.launchBtn.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [cv addSubview:self.launchBtn];

    // 状态行 (左: 状态; 右: 操作提示, 全宽不截断)
    self.statusLine = [self makeLabel:L(@"st_wait")
                                frame:NSMakeRect(margin, winH - 34 - statusH, 300, statusH)
                                 bold:NO size:11];
    self.statusLine.textColor = [NSColor secondaryLabelColor];
    self.statusLine.autoresizingMask = NSViewMinYMargin;
    [cv addSubview:self.statusLine];

    self.hintLabel = [self makeLabel:L(@"hint")
                               frame:NSMakeRect(W - margin - 300, winH - 34 - statusH + 1, 300, statusH)
                                bold:NO size:11];
    self.hintLabel.textColor = [NSColor tertiaryLabelColor];
    self.hintLabel.alignment = NSTextAlignmentRight;
    self.hintLabel.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [cv addSubview:self.hintLabel];

    // 底部按钮栏 (先建, 以便算 scroll 区域): 上排按钮, 下排全宽提示
    NSView* bar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, barH)];
    bar.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [cv addSubview:bar];

    self.apBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin, 50, 116, 28)];
    self.apBtn.title = L(@"行动力回满");
    self.apBtn.bezelStyle = NSBezelStyleRounded;
    self.apBtn.font = [NSFont systemFontOfSize:12];
    self.apBtn.target = self; self.apBtn.action = @selector(refillAP);
    [bar addSubview:self.apBtn];

    self.stBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin + 124, 50, 108, 28)];
    self.stBtn.title = L(@"压力清零");
    self.stBtn.bezelStyle = NSBezelStyleRounded;
    self.stBtn.font = [NSFont systemFontOfSize:12];
    self.stBtn.target = self; self.stBtn.action = @selector(clearStress);
    [bar addSubview:self.stBtn];

    self.spBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin + 240, 50, 128, 28)];
    self.spBtn.title = L(@"addsp");
    self.spBtn.bezelStyle = NSBezelStyleRounded;
    self.spBtn.font = [NSFont systemFontOfSize:12];
    self.spBtn.target = self; self.spBtn.action = @selector(addSP);
    [bar addSubview:self.spBtn];

    self.topBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin + 376, 54, 60, 20)];
    [self.topBtn setButtonType:NSButtonTypeSwitch];
    self.topBtn.title = L(@"置顶");
    self.topBtn.font = [NSFont systemFontOfSize:11];
    self.topBtn.state = NSControlStateValueOn;
    self.topBtn.target = self; self.topBtn.action = @selector(toggleTop:);
    [bar addSubview:self.topBtn];

    // 下排: 游戏加速 (Time.timeScale; 服务端不支持/未连接时禁用)
    self.speedLab = [self makeLabel:L(@"速度") frame:NSMakeRect(margin, 15, 44, 20) bold:NO size:12];
    [bar addSubview:self.speedLab];

    self.speedField = [[NSTextField alloc] initWithFrame:NSMakeRect(margin + 46, 11, 56, 27)];
    self.speedField.tag = 999;   // 避开字段 idx (0..36)
    self.speedField.delegate = self;
    self.speedField.alignment = NSTextAlignmentRight;
    self.speedField.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    self.speedField.placeholderString = @"2";
    self.speedField.enabled = NO;
    [bar addSubview:self.speedField];

    self.speedBtn = [[NSButton alloc] initWithFrame:NSMakeRect(margin + 110, 15, 64, 20)];
    [self.speedBtn setButtonType:NSButtonTypeSwitch];
    self.speedBtn.title = L(@"加速");
    self.speedBtn.font = [NSFont systemFontOfSize:10];
    self.speedBtn.enabled = NO;
    self.speedBtn.target = self; self.speedBtn.action = @selector(toggleSpeed:);
    [bar addSubview:self.speedBtn];

    self.speedTip = [self makeLabel:L(@"speed_tip")
                              frame:NSMakeRect(margin + 182, 15, W - margin * 2 - 182, 20)
                               bold:NO size:10];
    self.speedTip.textColor = [NSColor tertiaryLabelColor];
    [bar addSubview:self.speedTip];

    // 中部滚动区
    CGFloat scrollY = barH;
    CGFloat scrollH = winH - 34 - statusH - 6 - scrollY;
    self.scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, scrollY, W, scrollH)];
    self.scroll.hasVerticalScroller = YES;
    self.scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.scroll.drawsBackground = NO;
    [cv addSubview:self.scroll];

    self.doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, docH)];
    [self.scroll setDocumentView:self.doc];

    CGFloat cy = pad;
    for (NSString* cat in cats) {
        NSTextField* h = [self makeLabel:L(cat)
                                   frame:NSMakeRect(margin, docH - cy - 24, 140, 22) bold:YES size:14];
        h.textColor = [NSColor systemPinkColor];
        [self.doc addSubview:h];

        CGFloat tw = [h.stringValue sizeWithAttributes:@{NSFontAttributeName: h.font}].width;
        CGFloat lx = margin + tw + 12;
        NSBox* line = [[NSBox alloc] initWithFrame:NSMakeRect(lx, docH - cy - 13, W - margin - lx, 1)];
        line.boxType = NSBoxSeparator;
        [self.doc addSubview:line];
        [self.sectionRefs addObject:@{@"key": cat, @"header": h, @"line": line}];
        cy += headH;

        NSArray<NSNumber*>* items = grouped[cat];
        for (NSInteger r = 0; r < (NSInteger)items.count; r += 2) {
            for (NSInteger col = 0; col < 2 && r + col < (NSInteger)items.count; ++col) {
                NSInteger idx = items[r + col].integerValue;
                CGFloat gx = margin + col * (groupW + gutter);
                NSView* g = [self makeFieldGroup:idx
                                           frame:NSMakeRect(gx, docH - cy - rowH + 2, groupW, rowH)];
                [self.doc addSubview:g];
            }
            cy += rowH + rowGap;
        }
        cy += secGap - rowGap;
    }

    // 滚动到顶部 (doc 高于可视区时 AppKit 默认停在底部)
    [self.doc scrollPoint:NSMakePoint(0, docH)];

    [win makeKeyAndOrderFront:nil];
    [self updateTopLevel];
}

// ============ 语言 ============

- (NSString*)langBtnTitle { return @[@"简", @"繁", @"EN"][g_lang]; }

- (void)switchLang {
    g_lang = (TLang)((g_lang + 1) % 3);
    lang_save();
    [self reloadTexts];
}

- (void)reloadTexts {
    self.window.title = L(@"window_title");
    self.langBtn.title = [self langBtnTitle];
    self.langBtn.toolTip = L(@"lang_tip");
    self.apBtn.title = L(@"行动力回满");
    self.stBtn.title = L(@"压力清零");
    self.spBtn.title = L(@"addsp");
    self.topBtn.title = L(@"置顶");
    self.speedLab.stringValue = L(@"速度");
    self.speedBtn.title = L(@"加速");
    self.speedTip.stringValue = L(@"speed_tip");
    self.launchBtn.title = L(@"launch");
    self.logBtn.title = L(@"log");
    self.logBtn.toolTip = L(@"log_tip");
    self.hintLabel.stringValue = L(@"hint");
    for (NSDictionary* s in self.sectionRefs) {
        NSTextField* h = s[@"header"];
        NSView* line = s[@"line"];
        h.stringValue = L(s[@"key"]);
        CGFloat tw = [h.stringValue sizeWithAttributes:@{NSFontAttributeName: h.font}].width;
        NSRect lf = line.frame;
        lf.origin.x = 16 + tw + 12;
        lf.size.width = 560 - 16 - lf.origin.x;
        line.frame = lf;
    }
    for (RowModel* rm in self.rows) {
        rm.label.stringValue = L(defs()[rm.index].label);
        rm.lockBtn.title = L(@"锁");
    }
    [self refreshStatusText];
}

// ============ 置顶 ============

- (void)toggleTop:(NSButton*)b { [self updateTopLevel]; }
- (void)updateTopLevel {
    self.window.level = (self.topBtn.state == NSControlStateValueOn) ? NSFloatingWindowLevel : NSNormalWindowLevel;
}

// ============ 轮询与显示 ============

- (void)refreshStatusText {
    if (self.phaseKey) { self.statusLine.stringValue = L(self.phaseKey); return; }
    if (self.connected == 1)      self.statusLine.stringValue = L(@"st_conn");
    else if (self.connected == 2) self.statusLine.stringValue = L(@"st_save");
    else if ([self gameApp])      self.statusLine.stringValue = L(@"ph_boot");
    else                          self.statusLine.stringValue = L(@"st_off");
}

- (void)poll {
    dispatch_async(g_ioq, ^{
        NSString* resp = sock_cmd(@"ALL", YES);
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyAll:resp]; });
    });
}

- (void)applyAll:(NSString*)resp {
    if (!resp) {
        self.connected = 0;
        // 游戏进程已不在而仍处于启动阶段 → 阶段提示失效, 回到"未运行"
        if (self.phaseKey && ![self gameApp]) self.phaseKey = nil;
        [self refreshStatusText];
        for (RowModel* rm in self.rows) { rm.input.enabled = NO; rm.input.placeholderString = @"—"; }
        self.speedField.enabled = NO; self.speedBtn.enabled = NO;
        return;
    }
    // 连上了: 启动阶段结束
    self.phaseKey = nil;
    // 先清锁定标记, 再以服务器 L 行为准 (服务器是锁的真源)
    for (int i = 0; i < 64; ++i) lockOn[i] = NO;
    int conn = 0, hasStatus = 0;
    speedOK = NO;   // 无 P 行 (旧版 dylib) → 本轮禁用
    NSString* speedStr = nil;
    for (NSString* line in [resp componentsSeparatedByString:@"\n"]) {
        NSArray* p = [line componentsSeparatedByString:@" "];
        if (p.count < 2) continue;
        if ([p[0] isEqualToString:@"S"]) {
            if (p.count >= 3) { conn = [p[1] intValue]; hasStatus = [p[2] intValue]; }
        } else if ([p[0] isEqualToString:@"V"]) {
            NSInteger idx = [p[1] integerValue];
            if (idx < 0 || idx >= 64 || p.count < 4) continue;
            resolved[idx] = [p[2] intValue] != 0;
            values[idx] = (int32_t)[p[3] intValue];
        } else if ([p[0] isEqualToString:@"L"]) {
            NSInteger idx = [p[1] integerValue];
            if (idx < 0 || idx >= 64 || p.count < 3) continue;
            lockOn[idx] = YES;
            lockVal[idx] = (int32_t)[p[2] intValue];
        } else if ([p[0] isEqualToString:@"P"]) {
            if (p.count >= 3) { speedOK = YES; speedOn = [p[1] intValue] != 0; speedStr = p[2]; }
        }
    }
    self.connected = conn ? (hasStatus ? 1 : 2) : 0;
    [self refreshStatusText];

    // 加速控件同步 (timeScale 是全局量, 不需存档, 只要求游戏已连接)
    BOOL canSpeed = conn && speedOK;
    self.speedField.enabled = canSpeed;
    self.speedBtn.enabled = canSpeed;
    self.speedBtn.state = speedOn ? NSControlStateValueOn : NSControlStateValueOff;

    NSResponder* fr = self.window.firstResponder;
    if (canSpeed && speedStr && fr != self.speedField.currentEditor
        && ![self.speedField.stringValue isEqualToString:speedStr])
        self.speedField.stringValue = speedStr;

    for (RowModel* rm in self.rows) {
        NSInteger idx = rm.index;
        BOOL ok = resolved[idx];
        rm.input.enabled = ok;
        if (!ok) { rm.input.placeholderString = @"N/A"; continue; }
        NSTextField* f = rm.input;
        if (fr == f.currentEditor) continue;   // 正在编辑不覆盖
        NSString* s = [NSString stringWithFormat:@"%d", values[idx]];
        if (![f.stringValue isEqualToString:s]) f.stringValue = s;
        rm.lockBtn.state = lockOn[idx] ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

// ============ 编辑 / 锁定 / 按钮 ============

- (void)controlTextDidEndEditing:(NSNotification*)n {
    NSTextField* f = n.object;
    if (![f isKindOfClass:[NSTextField class]]) return;
    if (f.tag == 999) {   // 速度输入框: 校验 clamp, 加速锁定中则即时重发
        double v = f.stringValue.doubleValue;
        if (!(v >= 0.1)) v = 2.0;   // NaN/过小 → 默认 2
        if (v > 10.0) v = 10.0;
        f.stringValue = [NSString stringWithFormat:@"%g", v];
        if (self.speedBtn.state == NSControlStateValueOn) {
            NSString* cmd = [NSString stringWithFormat:@"SPEED 1 %g", v];
            dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
        }
        return;
    }
    NSInteger idx = f.tag;
    if (idx < 0 || idx >= (NSInteger)defs().size() || !resolved[idx]) return;
    long long v = [f.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].longLongValue;
    if (v > INT32_MAX) v = INT32_MAX;
    if (v < INT32_MIN) v = INT32_MIN;
    values[idx] = (int32_t)v;
    NSString* cmd = [NSString stringWithFormat:@"SET %ld %d", (long)idx, (int32_t)v];
    dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
}

- (void)toggleLock:(NSButton*)b {
    NSInteger idx = b.tag;
    if (idx < 0 || idx >= (NSInteger)defs().size() || !resolved[idx]) { b.state = NSControlStateValueOff; return; }
    BOOL on = (b.state == NSControlStateValueOn);
    lockOn[idx] = on;
    if (on) lockVal[idx] = values[idx];
    NSString* cmd = [NSString stringWithFormat:@"LOCK %ld %d %d", (long)idx, on ? 1 : 0, lockVal[idx]];
    dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
}

- (void)refillAP {
    int iAP = idx_of(@"行动力"), iMax = idx_of(@"行动力上限");
    if (iAP < 0 || iMax < 0 || !resolved[iAP] || !resolved[iMax]) return;
    values[iAP] = values[iMax];
    NSString* cmd = [NSString stringWithFormat:@"SET %d %d", iAP, values[iMax]];
    dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
}

- (void)clearStress {
    int iS = idx_of(@"压力");
    if (iS < 0 || !resolved[iS]) return;
    values[iS] = 0;
    dispatch_async(g_ioq, ^{ sock_cmd([NSString stringWithFormat:@"SET %d 0", iS], NO); });
}

- (void)addSP {
    int iSP = idx_of(@"技能点");
    if (iSP < 0 || !resolved[iSP]) return;
    long long v = (long long)values[iSP] + 100;
    if (v > INT32_MAX) v = INT32_MAX;
    values[iSP] = (int32_t)v;
    NSString* cmd = [NSString stringWithFormat:@"SET %d %d", iSP, (int32_t)v];
    dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
}

// 加速开关: ON = 以输入框倍率锁定 timeScale (服务端每 0.25s 回写); OFF = 恢复 1.0
- (void)toggleSpeed:(NSButton*)b {
    if (b.state == NSControlStateValueOn) {
        double v = self.speedField.stringValue.doubleValue;
        if (!(v >= 0.1)) v = 2.0;
        if (v > 10.0) v = 10.0;
        self.speedField.stringValue = [NSString stringWithFormat:@"%g", v];
        NSString* cmd = [NSString stringWithFormat:@"SPEED 1 %g", v];
        dispatch_async(g_ioq, ^{ sock_cmd(cmd, NO); });
    } else {
        dispatch_async(g_ioq, ^{ sock_cmd(@"SPEED 0 1", NO); });
    }
}

// ============ 游戏管理 ============

- (NSString*)runTask:(NSString*)path args:(NSArray<NSString*>*)args {
    NSTask* t = [NSTask new];
    t.launchPath = path;
    t.arguments = args;
    NSPipe* pipe = [NSPipe pipe];
    t.standardOutput = pipe;
    t.standardError = pipe;
    @try { [t launch]; } @catch (...) { return nil; }
    NSData* d = [[pipe fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

- (NSString*)findGame {
    NSString* steam = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam"];
    NSMutableArray<NSString*>* cands = [NSMutableArray arrayWithObject:
        [steam stringByAppendingPathComponent:@"steamapps/common/Magical Princess"]];
    NSString* vdf = [steam stringByAppendingPathComponent:@"config/libraryfolders.vdf"];
    NSString* txt = [NSString stringWithContentsOfFile:vdf encoding:NSUTF8StringEncoding error:nil];
    if (txt) {
        NSRegularExpression* re = [NSRegularExpression regularExpressionWithPattern:@"\"path\"\\s*\"([^\"]+)\""
                                                                            options:0 error:nil];
        for (NSTextCheckingResult* m in [re matchesInString:txt options:0 range:NSMakeRange(0, txt.length)]) {
            NSString* lib = [txt substringWithRange:[m rangeAtIndex:1]];
            [cands addObject:[lib stringByAppendingPathComponent:@"steamapps/common/Magical Princess"]];
        }
    }
    for (NSString* c in cands) {
        NSString* bin = [c stringByAppendingPathComponent:@"MagicalPrincess.app/Contents/MacOS/MagicalPrincess"];
        if ([NSFileManager.defaultManager isExecutableFileAtPath:bin]) return c;
    }
    return nil;
}

- (NSRunningApplication*)gameApp {
    return [NSRunningApplication
        runningApplicationsWithBundleIdentifier:@"com.neotro.magicalprincess"].firstObject;
}

- (BOOL)gameEntitled:(NSString*)appPath {
    NSString* out = [self runTask:@"/usr/bin/codesign" args:@[@"-d", @"--entitlements", @"-", appPath]];
    return out && [out containsString:@"allow-dyld-environment-variables"];
}

- (BOOL)resignGame:(NSString*)appPath {
    NSString* ent = [[NSBundle mainBundle] pathForResource:@"entitlements" ofType:@"plist"];
    [self runTask:@"/usr/bin/codesign"
             args:@[@"--force", @"--sign", @"-", @"-o", @"runtime", @"--timestamp=none",
                    @"--entitlements", ent, appPath]];
    return [self gameEntitled:appPath];
}

- (void)launchGame:(NSString*)root {
    NSString* bin = [root stringByAppendingPathComponent:@"MagicalPrincess.app/Contents/MacOS/MagicalPrincess"];
    NSString* dylib = [[NSBundle mainBundle] pathForResource:@"MagicalPrincessTrainer" ofType:@"dylib"];
    NSTask* t = [NSTask new];
    t.launchPath = bin;
    t.currentDirectoryPath = root;
    NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"DYLD_INSERT_LIBRARIES"] = dylib;
    t.environment = env;
    @try { [t launch]; } @catch (NSException* e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert* a = [NSAlert new];
            a.messageText = L(@"al_fail_t");
            a.informativeText = e.description;
            [a runModal];
        });
    }
}

- (void)alert:(NSString*)title msg:(NSString*)msg okBtn:(NSString*)ok cancel:(NSString*)cancel
     onOK:(void(^)(void))handler {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert* a = [NSAlert new];
        a.messageText = title;
        a.informativeText = msg;
        [a addButtonWithTitle:ok];
        if (cancel) [a addButtonWithTitle:cancel];
        if ([a runModal] == NSAlertFirstButtonReturn && handler) handler();
    });
}

- (void)setPhaseKeyOnMain:(NSString*)k {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.phaseKey = k;
        [self refreshStatusText];
    });
}

- (void)relaunchGame {
    self.phaseKey = nil;
    [self prepareGame];
}

// 一键在 Finder 中显示 trainer.log (用户反馈问题时需要)
- (void)openLog {
    NSString* root = self.gameRoot;
    if (!root) root = [self findGame];
    NSString* log = root ? [root stringByAppendingPathComponent:@"trainer.log"] : nil;
    if (log && [NSFileManager.defaultManager fileExistsAtPath:log]) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:log]]];
    } else {
        NSAlert* a = [NSAlert new];
        a.messageText = L(@"log_none_t");
        a.informativeText = L(@"log_none_m");
        [a runModal];
    }
}

- (void)prepareGame {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self setPhaseKeyOnMain:@"ph_locating"];
        NSString* root = [self findGame];
        if (!root) {
            [self setPhaseKeyOnMain:nil];
            [self alert:L(@"al_notfound_t") msg:L(@"al_notfound_m") okBtn:L(@"btn_ok") cancel:nil onOK:nil];
            return;
        }
        self.gameRoot = root;
        NSString* appPath = [root stringByAppendingPathComponent:@"MagicalPrincess.app"];

        if (![self gameEntitled:appPath]) {
            NSRunningApplication* running = [self gameApp];
            if (running) {
                [self setPhaseKeyOnMain:nil];
                [self alert:L(@"al_resign_t") msg:L(@"al_resign_m") okBtn:L(@"btn_ok") cancel:L(@"btn_cancel")
                       onOK:^{
                    [running terminate];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                        [self setPhaseKeyOnMain:@"ph_resign"];
                        if ([self resignGame:appPath]) {
                            [self setPhaseKeyOnMain:@"ph_launch"];
                            [self launchGame:root];
                            [self setPhaseKeyOnMain:@"ph_boot"];
                        } else {
                            [self setPhaseKeyOnMain:nil];
                        }
                    });
                }];
                return;
            }
            [self setPhaseKeyOnMain:@"ph_resign"];
            if (![self resignGame:appPath]) { [self setPhaseKeyOnMain:nil]; return; }
        }

        NSRunningApplication* running = [self gameApp];
        if (running) {
            // 已在运行: 若服务在线则直接用, 否则提示重启注入
            __block NSString* pong = nil;
            dispatch_sync(g_ioq, ^{ pong = sock_cmd(@"PING", NO); });
            if (pong) { [self setPhaseKeyOnMain:nil]; return; }   // 已注入, 直接用
            [self setPhaseKeyOnMain:nil];
            [self alert:L(@"al_relaunch_t") msg:L(@"al_relaunch_m") okBtn:L(@"btn_ok") cancel:L(@"btn_cancel")
                   onOK:^{
                [running terminate];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                               dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    [self setPhaseKeyOnMain:@"ph_launch"];
                    [self launchGame:root];
                    [self setPhaseKeyOnMain:@"ph_boot"];
                });
            }];
        } else {
            [self setPhaseKeyOnMain:@"ph_launch"];
            [self launchGame:root];
            [self setPhaseKeyOnMain:@"ph_boot"];
        }
    });
}

// ============ App 生命周期 ============

- (void)applicationDidFinishLaunching:(NSNotification*)n {
    lang_load();
    g_ioq = dispatch_queue_create("app.mptrainer.io", DISPATCH_QUEUE_SERIAL);

    // 菜单
    NSMenu* menubar = [NSMenu new];
    NSMenuItem* appItem = [NSMenuItem new];
    [menubar addItem:appItem];
    NSMenu* appMenu = [NSMenu new];
    [appMenu addItemWithTitle:L(@"退出") action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    NSMenuItem* winItem = [NSMenuItem new];
    [menubar addItem:winItem];
    NSMenu* winMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [winMenu addItemWithTitle:L(@"最小化") action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [winMenu addItemWithTitle:L(@"关闭") action:@selector(performClose:) keyEquivalent:@"w"];
    winItem.submenu = winMenu;
    NSApp.mainMenu = menubar;

    [self buildWindow];
    [NSApp activateIgnoringOtherApps:YES];

    [self prepareGame];

    [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer*) { [self poll]; }];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app { return NO; }

- (BOOL)applicationShouldHandleReopen:(NSApplication*)app hasVisibleWindows:(BOOL)flag {
    if (!flag) [self.window makeKeyAndOrderFront:nil];
    return YES;
}

@end

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        NSApplication* app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        TrainerApp* delegate = [TrainerApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
