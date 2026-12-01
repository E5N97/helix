#import "FoundationPrivate.h"
#import "LCMachOUtils.h"
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "utils.h"

#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/dyld_images.h>
#include <objc/runtime.h>
#include <objc/message.h>

#include <dlfcn.h>
#include <execinfo.h>
#include <signal.h>
#include <sys/mman.h>
#include <stdlib.h>
#include "../litehook/src/litehook.h"
#import "Tweaks/Tweaks.h"
#import <os/proc.h>
#include <mach-o/ldsyms.h>
#include <notify.h>
#include <stdatomic.h>
#import <Metal/Metal.h>
#include <mach/task_info.h>
#include <mach/thread_act.h>

extern char **environ;
static int (*appMain)(int, char**, char**);
NSUserDefaults *lcUserDefaults;
NSUserDefaults *lcSharedDefaults;
NSString *lcAppGroupPath;
NSString* lcAppUrlScheme;
NSBundle* lcMainBundle;
NSDictionary* guestAppInfo;
NSDictionary* guestContainerInfo;
NSString* lcGuestAppId;
NSString* lcLaunchURL;
bool isLiveProcess = false;
bool isSharedBundle = false;
bool isSideStore = false;
bool sideStoreExist = false;

@implementation NSUserDefaults(LiveContainer)
+ (instancetype)lcUserDefaults {
    return lcUserDefaults;
}
+ (instancetype)lcSharedDefaults {
    if(!lcSharedDefaults) {
        lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName: [LCSharedUtils appGroupID]];
    }
    return lcSharedDefaults;
}
+ (NSString *)lcAppGroupPath {
    return lcAppGroupPath;
}
+ (NSString *)lcAppUrlScheme {
    return lcAppUrlScheme;
}
+ (NSBundle *)lcMainBundle {
    return lcMainBundle;
}
+ (NSDictionary *)guestAppInfo {
    return guestAppInfo;
}

+ (NSDictionary *)guestContainerInfo {
    return guestContainerInfo;
}

+ (bool)isLiveProcess {
    return isLiveProcess;
}
+ (bool)isSharedApp {
    return isSharedBundle;
}
+ (bool)isSideStore {
    return isSideStore;
}
+ (bool)sideStoreExist {
    return sideStoreExist;
}

+ (NSString*)lcGuestAppId {
    return lcGuestAppId;
}
+ (NSString*)lcLaunchURL {
    return lcLaunchURL;
}
@end

static BOOL checkJITEnabled() {
#if TARGET_OS_MACCATALYST || TARGET_OS_SIMULATOR
    return YES;
#else
    if([lcUserDefaults boolForKey:@"LCIgnoreJITOnLaunch"]) {
        return NO;
    }
    // check if jailbroken
    if (access("/usr/lib/systemhook.dylib", R_OK) == 0) {
        return YES;
    }
    
    // check csflags
    int flags;
    csops(getpid(), 0, &flags, sizeof(flags));
    return (flags & CS_DEBUGGED) != 0;
#endif
}

static uint64_t rnd64(uint64_t v, uint64_t r) {
    r--;
    return (v + r) & ~r;
}

void overwriteMainCFBundle(void) {
    // Overwrite CFBundleGetMainBundle
    uint32_t *pc = (uint32_t *)CFBundleGetMainBundle;
    void **mainBundleAddr = 0;
    
#if !TARGET_OS_SIMULATOR
    if(@available(iOS 27.0, *)) {
        // at least in iOS 27.0 db1, the logic is inversed and the __mainBundle is right after the first tbz instruction
        while (true) {
            bool isTbz = ((*pc) & 0x7F000000) == 0x36000000;
            if (isTbz) {
                // adrp <- pc-1
                // tbz <- pc
                // ldr  <- addr
                mainBundleAddr = (void **)aarch64_emulate_adrp_ldr(*(pc-1), *(uint32_t *)(pc+1), (uint64_t)(pc-1));
                break;
            }
            ++pc;
        }
    } else {
#endif
        while (true) {
            uint64_t addr = aarch64_get_tbnz_jump_address(*pc, (uint64_t)pc);
            if (addr) {
                // adrp <- pc-1
                // tbnz <- pc
                // ...
                // ldr  <- addr
                mainBundleAddr = (void **)aarch64_emulate_adrp_ldr(*(pc-1), *(uint32_t *)addr, (uint64_t)(pc-1));
                break;
            }
            ++pc;
        }
#if !TARGET_OS_SIMULATOR
    }
#endif
    assert(mainBundleAddr != NULL);
    *mainBundleAddr = (__bridge void *)NSBundle.mainBundle._cfBundle;
}

void overwriteMainNSBundle(NSBundle *newBundle) {
    // Overwrite NSBundle.mainBundle
    // iOS 16: x19 is _MergedGlobals
    // iOS 17: x19 is _MergedGlobals+4

    NSString *oldPath = NSBundle.mainBundle.executablePath;
    uint32_t *mainBundleImpl = (uint32_t *)method_getImplementation(class_getClassMethod(NSBundle.class, @selector(mainBundle)));
    for (int i = 0; i < 20; i++) {
        void **_MergedGlobals = (void **)aarch64_emulate_adrp_add(mainBundleImpl[i], mainBundleImpl[i+1], (uint64_t)&mainBundleImpl[i]);
        if (!_MergedGlobals) continue;

        // In iOS 17, adrp+add gives _MergedGlobals+4, so it uses ldur instruction instead of ldr
        if ((mainBundleImpl[i+4] & 0xFF000000) == 0xF8000000) {
            uint64_t ptr = (uint64_t)_MergedGlobals - 4;
            _MergedGlobals = (void **)ptr;
        }

        for (int mgIdx = 0; mgIdx < 20; mgIdx++) {
            if (_MergedGlobals[mgIdx] == (__bridge void *)NSBundle.mainBundle) {
                _MergedGlobals[mgIdx] = (__bridge void *)newBundle;
                break;
            }
        }
    }

    assert(![NSBundle.mainBundle.executablePath isEqualToString:oldPath]);
}

typedef struct {
    void *gap_0x0[2];                  // 0x00, 0x08
    char *mainExecutablePath_old;      // 0x10
    void *gap_0x18;                    // 0x18
    char *mainExecutablePath_18_4;     // 0x20
    size_t mainExecutablePathLen_27_0; // 0x28
} DyldConfig;
typedef struct {
    void *gap_0x0;
    DyldConfig *dyldConfig;
} DyldAPI;

int hook__NSGetExecutablePath_overwriteExecPath(DyldAPI* dyldApiInstancePtr, char* newPath, uint32_t* bufsize) {
    assert(dyldApiInstancePtr != 0);
    DyldConfig* dyldConfig = dyldApiInstancePtr->dyldConfig;
    assert(dyldConfig != 0);
    
    char** mainExecutablePathPtr = 0;
    // mainExecutablePath is at 0x10 for iOS 15~18.3.2, 0x20 for iOS 18.4+
    if(dyldConfig->mainExecutablePath_old != 0 && dyldConfig->mainExecutablePath_old[0] == '/') {
        mainExecutablePathPtr = &(dyldConfig->mainExecutablePath_old);
    } else if (dyldConfig->mainExecutablePath_18_4 != 0 && dyldConfig->mainExecutablePath_18_4[0] == '/') {
        mainExecutablePathPtr = &(dyldConfig->mainExecutablePath_18_4);
    } else {
        assert(mainExecutablePathPtr != 0);
    }

    kern_return_t ret = builtin_vm_protect(mach_task_self(), (mach_vm_address_t)dyldConfig, sizeof(dyldConfig), false, PROT_READ | PROT_WRITE);
    if(ret != KERN_SUCCESS) {
        assert(os_tpro_is_supported());
        os_thread_self_restrict_tpro_to_rw();
    }
    *mainExecutablePathPtr = newPath;
    
    // in iOS 27, the length is also cached, it's at +0x28
    if(@available(iOS 27.0, *)) {
        dyldConfig->mainExecutablePathLen_27_0 = strlen(newPath);
    }
    
    if(ret != KERN_SUCCESS) {
        os_thread_self_restrict_tpro_to_ro();
    }

    return 0;
}

void overwriteExecPath(const char *newExecPath) {
    // dyld4 stores executable path in a different place (iOS 15.0 +)
    // https://github.com/apple-oss-distributions/dyld/blob/ce1cc2088ef390df1c48a1648075bbd51c5bbc6a/dyld/DyldAPIs.cpp#L802
    int (*orig__NSGetExecutablePath)(void* dyldPtr, char* buf, uint32_t* bufsize);
    performHookDyldApi("_NSGetExecutablePath", 2, (void**)&orig__NSGetExecutablePath, hook__NSGetExecutablePath_overwriteExecPath);
    _NSGetExecutablePath((char*)newExecPath, NULL);
    // put the original function back
    performHookDyldApi("_NSGetExecutablePath", 2, (void**)&orig__NSGetExecutablePath, orig__NSGetExecutablePath);
}

static void *getAppEntryPoint(void *handle) {
    uint32_t entryoff = 0;
    const struct mach_header_64 *header = (struct mach_header_64 *)getGuestAppHeader();
    uint8_t *imageHeaderPtr = (uint8_t*)header + sizeof(struct mach_header_64);
    struct load_command *command = (struct load_command *)imageHeaderPtr;
    for(int i = 0; i < header->ncmds; ++i) {
        if(command->cmd == LC_MAIN) {
            struct entry_point_command ucmd = *(struct entry_point_command *)imageHeaderPtr;
            entryoff = ucmd.entryoff;
            break;
        }
        imageHeaderPtr += command->cmdsize;
        command = (struct load_command *)imageHeaderPtr;
    }
    assert(entryoff > 0);
    return (void *)header + entryoff;
}

NSString *LCRunGuestExtension(NSDictionary *request, int argc, char *argv[], char *envp[], char *apple[]) {
    lcMainBundle = NSBundle.mainBundle;
    lcUserDefaults = NSUserDefaults.standardUserDefaults;
    [LCSharedUtils certificatePassword];
    isLiveProcess = true;
    lcAppUrlScheme = @"liveprocess";
    lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName:LCSharedUtils.appGroupID];
    lcAppGroupPath = [request[@"appGroupPath"] length] ? request[@"appGroupPath"] : nil;
    guestAppInfo = request[@"guestAppInfo"];
    guestContainerInfo = request[@"guestContainerInfo"];

    static NSMutableArray<NSURL *> *accessedURLs;
    accessedURLs = [NSMutableArray array];
    for (NSData *bookmark in request[@"bookmarks"]) {
        NSError *error = nil;
        BOOL stale = NO;
        NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:&error];
        if (!url || ![url startAccessingSecurityScopedResource]) {
            return error.localizedDescription ?: @"Unable to access the guest extension or its container";
        }
        [accessedURLs addObject:url];
    }
    NSString *bundlePath = request[@"bundlePath"];
    NSString *homePath = request[@"containerPath"];
    NSString *lcHomePath = request[@"lcHomePath"];

    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];

    lcGuestAppId = bundle.bundleIdentifier;
    NSString *originalHome = NSHomeDirectory();
    setenv("LP_HOME_PATH", originalHome.fileSystemRepresentation, 1);
    setenv("LC_HOME_PATH", lcHomePath.fileSystemRepresentation, 1);
    setenv("HOME", homePath.fileSystemRepresentation, 1);
    setenv("CFFIXED_USER_HOME", homePath.fileSystemRepresentation, 1);
    setenv("TMPDIR", [[homePath stringByAppendingPathComponent:@"tmp"] stringByAppendingString:@"/"].fileSystemRepresentation, 1);
    overwriteMainNSBundle(bundle);
    overwriteMainCFBundle();
    const char *executablePath = strdup(bundle.executablePath.fileSystemRepresentation);
    *_CFGetProcessPath() = executablePath;
    overwriteExecPath(executablePath);
    NUDGuestHooksInit();
    NSFMGuestExtensionHooksInit(request[@"parentContainerPath"]);
    NSURLSCGuestHooksInit();
    GuestExtensionHooksInit();

    if (!LCSharedUtils.certificatePassword && !isSideStore) {
#if !TARGET_OS_SIMULATOR
        if(@available(iOS 26.0 ,*))  {
            return @"JITLess mode is required since iOS 26. Please set it up in settings. \nPlease go to LiveContainer settings -> tap \"Import Certificate from SideStore\" / \"Import Certificate\"";
        }
#endif
        if (checkJITEnabled()) init_bypassDyldLibValidation();
    }
    DyldHooksInit(false, true, 0);
    appMainImageIndex = _dyld_image_count();
    __block void *handle = NULL;
    void (^load)(void) = ^{
        handle = dlopen_nolock(bundle.executablePath.fileSystemRepresentation, RTLD_LAZY | RTLD_GLOBAL | RTLD_FIRST);
    };
    NSDictionary *patchInfo = [NSDictionary dictionaryWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"LCAppExtension.plist"]];
    if (@available(iOS 27.0, *)) {
        if ([patchInfo[@"segCountMismatch"] boolValue]) bypass_linkedit_checks(load);
        else load();
    } else {
        load();
    }
    if (!handle) {
        const char *error = dlerror();
        return error ? @(error) : @"Unable to load the guest extension";
    }
    appExecutableHandle = handle;
    
    appMain = getAppEntryPoint(handle);
    if (!appMain) {
        return @"Could not find the main entry point";
    }
    appMain(argc, argv, envp);
    
    return nil;
}

// A small Liquid Glass bubble at the bottom of the game: "<Game> · JIT on". Added to the
// game's own key window for a moment (no extra window, so orientation and focus are untouched).
static void helixShowPill(NSString *text, NSString *symbol, UIColor *tint) {
    UIWindow *host = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        host = ((UIWindowScene *)scene).keyWindow ?: ((UIWindowScene *)scene).windows.firstObject;
        if (host) break;
    }
    if (!host) return;

    UIVisualEffect *effect;
    if (@available(iOS 26.0, *)) effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    else effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:effect];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.userInteractionEnabled = NO;
    pill.layer.cornerRadius = 20;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.clipsToBounds = YES;

    UIImageView *bolt = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    bolt.tintColor = tint;
    bolt.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold];
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    label.textColor = UIColor.labelColor;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[bolt, label]];
    row.spacing = 7;
    row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [pill.contentView addSubview:row];
    [host addSubview:pill];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:pill.contentView.leadingAnchor constant:16],
        [row.trailingAnchor constraintEqualToAnchor:pill.contentView.trailingAnchor constant:-16],
        [row.centerYAnchor constraintEqualToAnchor:pill.contentView.centerYAnchor],
        [pill.heightAnchor constraintEqualToConstant:40],
        [pill.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [pill.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:-20],
    ]];
    pill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    pill.alpha = 0;
    pill.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:0 animations:^{
        pill.alpha = 1;
        pill.transform = CGAffineTransformIdentity;
    } completion:^(BOOL done) {
        [UIView animateWithDuration:0.3 delay:2.4 options:0 animations:^{
            pill.alpha = 0;
            pill.transform = CGAffineTransformMakeScale(0.96, 0.96);
        } completion:^(BOOL finished) { [pill removeFromSuperview]; }];
    }];
}

static NSString *helixGameName(void) {
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
    return name ?: @"";
}

static void helixShowJITBubble(void) {
    NSString *name = helixGameName();
    helixShowPill(name.length ? [NSString stringWithFormat:@"%@ · JIT on", name] : @"JIT on", @"bolt.fill", UIColor.systemYellowColor);
}


static void helixScheduleJITBubble(void) {
    __block id token = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        [NSNotificationCenter.defaultCenter removeObserver:token];
        // Give the game a moment to put its window up.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            helixShowJITBubble();
        });
    }];
}

// Built-in JIT. Helix can't debug itself, so its LiveProcess helper runs invisibly
// as the debugger (loading the JIT code from LiveContainerSwiftUI) and attaches to
// this process. The game waits here until the debugger has attached.
static NSExtension *helixJITExtension;
static NSURL *helixGameLogURL;
static NSUUID *helixJITRequest;
static BOOL helixJITHelperRunning;
static pid_t helixJITHelperPid;
static BOOL helixAwaitingReattach;
static void helixStartJITWatchdog(NSDictionary *pending);

/// Tells the helper's extension the game is in front, which resumes a frozen helper (keeping its
/// debug connection) and holds it awake while the game is on screen.
static void helixReviveJITHelper(void) {
    NSExtension *ext = helixJITExtension;
    if (!ext || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    for (NSString *name in @[@"_hostWillEnterForegroundNote:", @"_hostDidBecomeActiveNote:"]) {
        SEL sel = NSSelectorFromString(name);
        if ([ext respondsToSelector:sel]) ((void (*)(id, SEL, id))objc_msgSend)(ext, sel, nil);
    }
}

/// Starts the helper invisibly with `info` (pairing, script, port). With `wait`, blocks until
/// this process is being debugged or the helper ends; returns an error message, or nil.
static NSString *helixStartJITHelper(NSDictionary *pending, BOOL wait) {
    NSString *extID = [[@"com.E5N97.helix" stringByAppendingPathExtension:LCSharedUtils.teamIdentifier] stringByAppendingPathExtension:@"LiveProcess"];
    NSError *error = nil;
    helixJITExtension = [NSExtension extensionWithIdentifier:extID error:&error];
    if (!helixJITExtension) {
        return [NSString stringWithFormat:@"Helix couldn't start its JIT helper (%@). Reinstall Helix in SideStore and keep app extensions.", error.localizedDescription ?: @"not found"];
    }
    helixJITExtension.preferredLanguages = @[];
    NSMutableDictionary *info = pending.mutableCopy;
    info[@"customPayloadDylib"] = [NSUserDefaults.lcMainBundle.privateFrameworksPath stringByAppendingPathComponent:@"LiveContainerSwiftUI.framework/LiveContainerSwiftUI"];
    info[@"customPayloadEntry"] = @"helix_jit_helper_main";
    info[@"helixJITPid"] = @(getpid());
    NSExtensionItem *item = [NSExtensionItem new];
    item.userInfo = info;
    if (!helixGameLogURL) helixGameLogURL = [LCSharedUtils.appGroupPath URLByAppendingPathComponent:@"Helix/JIT.log"];

    __block BOOL ended = NO;
    helixJITHelperRunning = YES;
    [helixJITExtension setRequestCancellationBlock:^(NSUUID *uuid, NSError *e) { ended = YES; helixJITHelperRunning = NO; }];
    [helixJITExtension setRequestInterruptionBlock:^(NSUUID *uuid) { ended = YES; helixJITHelperRunning = NO; }];
    helixJITHelperPid = 0;
    helixJITRequest = nil;
    NSExtension *ext = helixJITExtension;
    [helixJITExtension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *identifier) {
        if (!identifier) { ended = YES; helixJITHelperRunning = NO; }
        else { helixJITRequest = identifier; helixJITHelperPid = [ext pidForRequestIdentifier:identifier]; }
    }];
    helixStartJITWatchdog(pending);
    // NSExtension follows the host's state. It suspends the extension when the host resigns
    // active or goes to the background (another window focused, an alert, Control Centre), so
    // those signals are dropped. The "host is active / entering foreground" ones are kept: they
    // give the helper a foreground assertion while the game is on screen. Without them iOS treats
    // the helper as background and freezes it about a minute in (JIT drops in BCD's menus).
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    void (^dropPausing)(void) = ^{
        [NSNotificationCenter.defaultCenter removeObserver:ext name:UIApplicationWillResignActiveNotification object:nil];
        [NSNotificationCenter.defaultCenter removeObserver:ext name:UIApplicationDidEnterBackgroundNotification object:nil];
    };
    dropPausing();
    for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification]) {
        __block id token = [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            dropPausing();
            [NSNotificationCenter.defaultCenter removeObserver:token];
            helixReviveJITHelper();
        }];
    }
    if (!wait) return nil;
    for (int i = 0; i < 300 && !checkJITEnabled() && !ended; i++) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, false);
    }
    if (checkJITEnabled()) return nil;
    return ended ? @"Helix's JIT helper stopped before JIT was on. Settings → JIT → Last JIT log shows why."
                 : @"Helix couldn't turn on JIT in time. Make sure LocalDevVPN is connected, then try again. Settings → JIT → Last JIT log shows details.";
}

BOOL helixJITHelperIsRunning(void) {
    // The extension callbacks don't always fire when the helper exits; check the process too.
    // The sandbox can refuse kill(pid, 0) with EPERM for a live helper: only ESRCH means it's gone.
    if (helixJITHelperRunning && helixJITHelperPid > 0 && kill(helixJITHelperPid, 0) != 0 && errno == ESRCH) helixJITHelperRunning = NO;
    return helixJITHelperRunning;
}

/// Re-attaches the debugger to this running game (no relaunch). For games that drop JIT
/// after a while, from the floating JIT button or the game's own "enable JIT" link.
BOOL helixReattachJIT(NSData *script) {
    if (helixJITHelperIsRunning()) {
        helixShowPill(@"JIT is still attached", @"bolt.fill", UIColor.systemYellowColor);
        return YES;
    }
    NSString *app = [lcUserDefaults stringForKey:@"helix.running.app"];
    NSDictionary *pending = [NSClassFromString(@"LCSharedUtils") helixPendingForApp:app script:script];
    if (!pending) return NO;
    // Only the attach confirmation shows "JIT on" (the watchdog's "attached" handler).
    helixAwaitingReattach = YES;
    NSString *error = helixStartJITHelper(pending, NO);
    if (error) {
        helixAwaitingReattach = NO;
        helixShowPill(@"Couldn't re-enable JIT", @"exclamationmark.triangle.fill", UIColor.systemOrangeColor);
        NSLog(@"[Helix JIT] %@", error);
    } else {
        helixShowPill(@"Re-enabling JIT…", @"bolt", UIColor.systemYellowColor);
    }
    return YES;
}

// Auto re-attach. iOS pauses or ends the helper after a while (often when a game sits in its
// menus), and the game loses JIT. While attached, the helper sends a heartbeat every 2 s.
// While the game is on screen, if the heartbeat stops, end that helper and start a fresh one.
// A session the script ended on purpose (it detached, e.g. Kronos) is left alone.
static NSDictionary *helixWatchPending;
static CFAbsoluteTime helixLastBeat, helixActiveSince, helixLastRestart;
static BOOL helixHelperAttached, helixSessionFinished;
static int helixRestarts;

static BOOL helixAutoReattachEnabled(void) {
    // Off unless turned on: most games (BCD) hold JIT fine once launched.
    return [lcUserDefaults boolForKey:@"helix.jit.autoReattach"];
}

/// Adds a line from the game's side to Settings → JIT → Last JIT log.
static void helixGameLog(NSString *line) {
    NSLog(@"[Helix JIT] %@", line);
    NSURL *url = helixGameLogURL;
    if (!url) return;
    NSString *stamp = [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle];
    NSData *data = [[NSString stringWithFormat:@"[%@] Game: %@\n", stamp, line] dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingToURL:url error:nil];
    if (!file) return;
    [file seekToEndOfFile];
    [file writeData:data];
    [file closeFile];
}

/// Ends the current helper and starts a new one. Last resort only: while the old helper's
/// process exists, the device keeps its debug session (and the game keeps JIT), and a new
/// helper is refused ("E96") until the device lets that session go.
static void helixRestartJITHelper(BOOL killOld) {
    helixRestarts++;
    helixLastRestart = CFAbsoluteTimeGetCurrent();
    helixHelperAttached = NO;
    if (killOld && helixJITExtension && helixJITRequest) [helixJITExtension _kill:SIGKILL];
    helixJITHelperRunning = NO;
    NSMutableDictionary *pending = helixWatchPending.mutableCopy;
    pending[@"date"] = NSDate.date;
    pending[@"helixReattach"] = @YES;
    helixAwaitingReattach = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((killOld ? 1.5 : 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *error = helixStartJITHelper(pending, NO);
        if (error) {
            helixAwaitingReattach = NO;
            helixShowPill(@"Couldn't re-enable JIT", @"exclamationmark.triangle.fill", UIColor.systemOrangeColor);
            helixGameLog(error);
        }
    });
}

static CFAbsoluteTime helixForceRestartUntil;

/// Wakes the helper. If it answers, JIT never went away. If its process is gone, starts a new
/// one. If it's still there but silent, it's left alone: ending it would end the debug session
/// that's still giving the game JIT. A second manual press soon after replaces it anyway.
static void helixReviveOrReplace(BOOL manual) {
    CFAbsoluteTime asked = CFAbsoluteTimeGetCurrent();
    // Auto checks stay quiet unless a new helper is actually needed.
    if (manual) helixShowPill(@"Re-enabling JIT…", @"bolt", UIColor.systemYellowColor);
    helixReviveJITHelper();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (helixLastBeat > asked) {
            helixGameLog(@"The helper answered: JIT is still on.");
            if (manual) helixShowJITBubble();
            return;
        }
        if (!helixJITHelperIsRunning()) {
            helixGameLog(@"The helper has ended. Starting a new one.");
            if (!manual) helixShowPill(@"Re-enabling JIT…", @"bolt", UIColor.systemYellowColor);
            helixRestartJITHelper(NO);
            return;
        }
        if (manual) {
            helixGameLog(@"The helper is still running but didn't answer. Left alone; press again to replace it.");
            helixForceRestartUntil = CFAbsoluteTimeGetCurrent() + 60;
            helixShowPill(@"JIT helper is paused. Press again to restart it", @"bolt.slash", UIColor.systemOrangeColor);
        } else {
            helixGameLog(@"The helper is still running but didn't answer. Left alone so the game keeps its JIT session.");
        }
    });
}

static BOOL helixLostWhileAway;
/// JIT is gone for sure (the device dropped the session): with auto reconnect, start a new
/// helper straight away (nothing is left to wait for); otherwise tell the player how.
static void helixHandleLostJIT(void) {
    helixLostWhileAway = NO;
    if (helixSessionFinished) return;
    if (helixAutoReattachEnabled()) {
        helixGameLog(@"JIT connection lost. Reconnecting (auto reconnect).");
        helixShowPill(@"Re-enabling JIT…", @"bolt", UIColor.systemYellowColor);
        helixRestartJITHelper(NO);
    } else {
        helixGameLog(@"JIT connection lost. Waiting for L3 + R3 or ⌘J.");
        helixShowPill(@"JIT dropped. Hold L3 + R3 or press ⌘J", @"bolt.slash", UIColor.systemOrangeColor);
    }
}

static void helixCheckJITHeartbeat(void) {
    if (!helixWatchPending || helixSessionFinished || !helixHelperAttached) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // While on screen, keep reminding the helper's extension that the game is in front, so iOS
    // doesn't treat the helper as a background process and freeze it.
    static CFAbsoluteTime lastNudge;
    if (now - lastNudge > 15) { lastNudge = now; helixReviveJITHelper(); }
    if (!helixAutoReattachEnabled()) return;
    // Back on screen: the helper is told to resume; give it a moment.
    if (now - helixActiveSince < 5) return;
    if (now - helixLastBeat < 10) return;
    // Don't loop: wait between tries, and stop after a few in a row that never attached.
    if (now - helixLastRestart < 30 || helixRestarts >= 5) return;
    helixLastRestart = now;
    helixGameLog([NSString stringWithFormat:@"No heartbeat from the helper for %.0f s (auto reconnect).", now - helixLastBeat]);
    helixReviveOrReplace(NO);
}

// Re-enable JIT by hand: hold L3 + R3 for 5 s on a controller, or press Cmd+J (or Ctrl+J) on a
// keyboard. The game's own controller and keyboard handlers are never replaced.
static void helixManualReattach(NSString *how) {
    if (!helixWatchPending) return;
    static CFAbsoluteTime last;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 2) return;   // key repeat
    last = now;
    helixGameLog([NSString stringWithFormat:@"%@ pressed.", how]);
    helixRestarts = 0;
    if (now < helixForceRestartUntil) {
        helixForceRestartUntil = 0;
        helixGameLog(@"Second press: replacing the helper.");
        helixShowPill(@"Restarting JIT…", @"bolt", UIColor.systemYellowColor);
        helixRestartJITHelper(YES);
        return;
    }
    if (now - helixLastBeat < 4 && helixHelperAttached) {
        helixShowJITBubble();                        // the helper is alive and attached: JIT is already on
        return;
    }
    if (!helixJITHelperIsRunning()) {                // nothing to wake: start a new helper right away
        helixGameLog(@"No helper running. Starting a new one.");
        helixShowPill(@"Re-enabling JIT…", @"bolt", UIColor.systemYellowColor);
        helixRestartJITHelper(NO);
        return;
    }
    helixReviveOrReplace(YES);
}

// Controllers the game itself has found. Helix never asks GameController for devices on its own:
// that makes iOS announce the controller and keyboard before the game is listening, and a game
// that waits for those announcements never sees them (BCD lost its keyboard this way).
// GameController isn't linked here either, so it only loads if the game uses it.
static NSMutableSet *helixGameControllers;

static NSString *helixGCName(const char *symbol) {
    NSString * const *value = (NSString * const *)dlsym(RTLD_DEFAULT, symbol);
    return value && *value ? *value : @(symbol);
}

static id helixGet(id object, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [object respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(object, sel) : nil;
}

static BOOL helixButtonDown(id pad, NSString *name) {
    id button = helixGet(pad, name);
    SEL sel = NSSelectorFromString(@"isPressed");
    return [button respondsToSelector:sel] && ((BOOL (*)(id, SEL))objc_msgSend)(button, sel);
}

static void helixPollJITShortcut(void) {
    static CFAbsoluteTime heldSince;
    static BOOL hinted, fired;
    if (!helixGameControllers.count) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) { heldSince = 0; return; }

    BOOL sticks = NO;
    for (id c in helixGameControllers) {
        id pad = helixGet(c, @"extendedGamepad");
        if (helixButtonDown(pad, @"leftThumbstickButton") && helixButtonDown(pad, @"rightThumbstickButton")) { sticks = YES; break; }
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (sticks) {
        if (!heldSince) { heldSince = now; hinted = fired = NO; }
        if (!hinted && now - heldSince > 1) {
            hinted = YES;
            helixShowPill(@"Keep holding to re-enable JIT", @"bolt", UIColor.systemYellowColor);
        }
        if (!fired && now - heldSince >= 5) { fired = YES; helixManualReattach(@"L3 + R3"); }
    } else {
        heldSince = 0;
    }

}

// Cmd+J / Ctrl+J, registered as key commands on UIApplication. Nothing else about the
// game's keyboard input is touched.
static void helixWatchCmdJ(void) {
    // Settings → JIT → Keyboard shortcut (on unless turned off).
    if ([lcUserDefaults objectForKey:@"helix.jit.keyboardShortcut"] && ![lcUserDefaults boolForKey:@"helix.jit.keyboardShortcut"]) {
        helixGameLog(@"Keyboard shortcut is off; the game's keyboard is untouched.");
        return;
    }
    // A key command on UIApplication, the end of every responder chain.
    SEL action = NSSelectorFromString(@"helixJITKeyCommand:");
    class_addMethod(UIApplication.class, action, imp_implementationWithBlock(^(id app, UIKeyCommand *cmd) {
        helixManualReattach((cmd.modifierFlags & UIKeyModifierCommand) ? @"⌘J (key command)" : @"⌃J (key command)");
    }), "v@:@");
    Method kc = class_getInstanceMethod(UIApplication.class, @selector(keyCommands));
    IMP kcOriginal = method_getImplementation(kc);
    static NSArray<UIKeyCommand *> *ours;
    NSMutableArray *list = [NSMutableArray array];
    for (NSNumber *flags in @[@(UIKeyModifierCommand), @(UIKeyModifierControl)]) {
        UIKeyCommand *c = [UIKeyCommand keyCommandWithInput:@"j" modifierFlags:flags.integerValue action:action];
        c.wantsPriorityOverSystemBehavior = YES;
        [list addObject:c];
    }
    ours = list;
    IMP withOurs = imp_implementationWithBlock(^NSArray *(UIApplication *app) {
        NSArray *theirs = ((NSArray *(*)(id, SEL))kcOriginal)(app, @selector(keyCommands));
        return theirs.count ? [theirs arrayByAddingObjectsFromArray:ours] : ours;
    });
    // keyCommands is usually inherited from UIResponder: add it to UIApplication only, never
    // change UIResponder's (that would touch every view).
    if (!class_addMethod(UIApplication.class, @selector(keyCommands), withOurs, method_getTypeEncoding(kc))) {
        method_setImplementation(kc, withOurs);
    }

}

// Notes in the JIT log how the keyboard reaches the game, for the first few presses. Only looks:
// every event is passed on unchanged.
static BOOL helixGameSawKeyboard;
static void helixTraceKeyboard(void) {
    Method m = class_getInstanceMethod(UIApplication.class, @selector(sendEvent:));
    IMP original = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UIApplication *app, UIEvent *event) {
        static int logged;
        if (logged < 3 && event.type == UIEventTypePresses) {
            UIPress *press = ((UIPressesEvent *)event).allPresses.anyObject;
            if (press.phase == UIPressPhaseBegan && press.key) {
                logged++;
                UIWindow *key = nil;
                for (UIScene *scene in app.connectedScenes) {
                    if ([scene isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)scene).keyWindow) { key = ((UIWindowScene *)scene).keyWindow; break; }
                }
                id responder = helixGet(key, @"firstResponder");
                NSString *line = [NSString stringWithFormat:@"Keyboard: key %ld reached the game (first responder: %@).",
                                  (long)press.key.keyCode, responder ? NSStringFromClass([responder class]) : @"none"];
                if (helixGameSawKeyboard) {
                    id input = helixGet(helixGet(NSClassFromString(@"GCKeyboard"), @"coalescedKeyboard"), @"keyboardInput");
                    line = [line stringByAppendingFormat:@" GameController key handler: %@.", helixGet(input, @"keyChangedHandler") ? @"set by the game" : @"not set"];
                }
                helixGameLog(line);
            }
        }
        ((void (*)(id, SEL, UIEvent *))original)(app, @selector(sendEvent:), event);
    }));
}

/// Learns about controllers and keyboards only when the game's own GameController use finds them.
static void helixWatchGameControllers(void) {
    helixGameControllers = [NSMutableSet set];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:helixGCName("GCControllerDidConnectNotification") object:nil queue:nil usingBlock:^(NSNotification *n) {
        id controller = n.object;
        if (!controller) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!helixGameControllers.count) helixGameLog(@"The game found a controller. L3 + R3 is ready.");
            [helixGameControllers addObject:controller];
        });
    }];
    [center addObserverForName:helixGCName("GCControllerDidDisconnectNotification") object:nil queue:nil usingBlock:^(NSNotification *n) {
        id controller = n.object;
        if (controller) dispatch_async(dispatch_get_main_queue(), ^{ [helixGameControllers removeObject:controller]; });
    }];
    [center addObserverForName:helixGCName("GCKeyboardDidConnectNotification") object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!helixGameSawKeyboard) helixGameLog(@"The game's GameController found the keyboard.");
            helixGameSawKeyboard = YES;
        });
    }];
}

static void helixStartJITWatchdog(NSDictionary *pending) {
    helixWatchPending = pending;
    helixSessionFinished = NO;
    static BOOL started;
    if (started) return;
    started = YES;
    helixWatchGameControllers();   // before the game runs, so its first announcements are seen
    static int alive, attached, finished;
    notify_register_dispatch("com.E5N97.helix.jit.alive", &alive, dispatch_get_main_queue(), ^(int t) {
        helixLastBeat = CFAbsoluteTimeGetCurrent();
        helixHelperAttached = YES;
    });
    notify_register_dispatch("com.E5N97.helix.jit.attached", &attached, dispatch_get_main_queue(), ^(int t) {
        helixLastBeat = CFAbsoluteTimeGetCurrent();
        helixHelperAttached = YES;
        helixRestarts = 0;
        if (helixAwaitingReattach) {
            helixAwaitingReattach = NO;
            helixShowJITBubble();
        }
    });
    notify_register_dispatch("com.E5N97.helix.jit.finished", &finished, dispatch_get_main_queue(), ^(int t) {
        helixSessionFinished = YES;
    });
    // The helper's connection to the device broke (usually: iOS froze the helper for too long).
    static int lost;
    notify_register_dispatch("com.E5N97.helix.jit.lost", &lost, dispatch_get_main_queue(), ^(int t) {
        helixHelperAttached = NO;
        helixJITHelperRunning = NO;
        helixLostWhileAway = YES;
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) helixHandleLostJIT();
        else helixGameLog(@"JIT connection lost while the game was in the background.");
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        helixActiveSince = CFAbsoluteTimeGetCurrent();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            helixActiveSince = CFAbsoluteTimeGetCurrent();
            helixGameLog(@"Game is in front.");
            helixReviveJITHelper();   // back in front: resume a helper iOS froze while we were away
            if (helixLostWhileAway) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (helixLostWhileAway) helixHandleLostJIT();
            });
            // Returning to the game is the moment JIT is needed again: check right after the grace period.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ helixCheckJITHeartbeat(); });
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            helixGameLog(@"Game went to the background.");
        }];
        helixGameLog(@"Watching for JIT shortcuts (L3 + R3 for 5 s once the game finds a controller, ⌘J or ⌃J).");
        helixTraceKeyboard();
        [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *timer) { helixCheckJITHeartbeat(); }];
        [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) { helixPollJITShortcut(); }];
        helixWatchCmdJ();
    });
}

static NSString *helixStartBuiltInJIT(void) {
    NSDictionary *pending = [lcUserDefaults dictionaryForKey:@"helix.jit.pending"];
    if (!pending) return nil;
    [lcUserDefaults removeObjectForKey:@"helix.jit.pending"];
    NSDate *date = pending[@"date"];
    if (![date isKindOfClass:NSDate.class] || -date.timeIntervalSinceNow > 120) return nil;
    if (checkJITEnabled()) return nil;
    NSString *error = helixStartJITHelper(pending, YES);
    if (!error) helixScheduleJITBubble();
    return error;
}

// Performance pill: an optional Liquid Glass readout in the game's top corner with frame rate,
// memory, CPU and heat. Frames are counted where the game hands them to the screen (Metal's
// nextDrawable, OpenGL's presentRenderbuffer:). Doesn't take touches, so it can't get in the way.
static atomic_uint helixFrames;
static UIVisualEffectView *helixPerfPill;
static UILabel *helixPerfLabel;
static UIView *helixPerfDot;
static NSLayoutConstraint *helixPerfHeight;
static BOOL helixPerfCompact;
static NSArray<NSString *> *helixPerfLastParts;

/// Shows the latest reading at the current size (full, or tiny: first stat only).
static void helixRenderPerfText(void) {
    NSArray *parts = helixPerfLastParts ?: @[];
    if (helixPerfCompact && parts.count > 1) parts = @[parts.firstObject];
    helixPerfLabel.font = [UIFont monospacedDigitSystemFontOfSize:helixPerfCompact ? 10 : 12 weight:UIFontWeightSemibold];
    helixPerfHeight.constant = helixPerfCompact ? 20 : 28;
    helixPerfPill.layer.cornerRadius = helixPerfHeight.constant / 2;
    helixPerfLabel.text = [parts componentsJoinedByString:@"  ·  "];
    helixPerfPill.hidden = parts.count == 0;
}

static void helixCountFrames(Class cls, SEL sel) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m) return;
    IMP original = method_getImplementation(m);
    if (sel == @selector(nextDrawable)) {
        method_setImplementation(m, imp_implementationWithBlock(^id(id self) {
            atomic_fetch_add_explicit(&helixFrames, 1, memory_order_relaxed);
            return ((id (*)(id, SEL))original)(self, sel);
        }));
    } else {
        method_setImplementation(m, imp_implementationWithBlock(^BOOL(id self, NSUInteger target) {
            atomic_fetch_add_explicit(&helixFrames, 1, memory_order_relaxed);
            return ((BOOL (*)(id, SEL, NSUInteger))original)(self, sel, target);
        }));
    }
}

// GPU busy time: each Metal command buffer the game commits reports when the GPU started and
// finished it. Summed per second, that's how busy the GPU was (overlapping work is capped at 100%).
static _Atomic double helixGPUSeconds;
static BOOL helixGPUHooked;

static void helixHookGPU(void) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> probe = [queue commandBuffer];
    Class cls = probe ? [(NSObject *)probe class] : nil;
    Method m = cls ? class_getInstanceMethod(cls, @selector(commit)) : NULL;
    if (!m) return;
    IMP original = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id<MTLCommandBuffer> buffer) {
        if (buffer.status == MTLCommandBufferStatusNotEnqueued || buffer.status == MTLCommandBufferStatusEnqueued) {
            [buffer addCompletedHandler:^(id<MTLCommandBuffer> done) {
                double t = done.GPUEndTime - done.GPUStartTime;
                if (t > 0 && t < 1) {
                    double cur = atomic_load(&helixGPUSeconds), next;
                    do { next = cur + t; } while (!atomic_compare_exchange_weak(&helixGPUSeconds, &cur, next));
                }
            }];
        }
        ((void (*)(id, SEL))original)(buffer, @selector(commit));
    }));
    helixGPUHooked = YES;
}

static double helixMemoryGB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.phys_footprint / 1073741824.0;
}

static int helixCPUPercent(void) {
    thread_act_array_t threads;
    mach_msg_type_number_t n = 0;
    if (task_threads(mach_task_self(), &threads, &n) != KERN_SUCCESS) return 0;
    double total = 0;
    for (mach_msg_type_number_t i = 0; i < n; i++) {
        thread_basic_info_data_t info;
        mach_msg_type_number_t c = THREAD_BASIC_INFO_COUNT;
        if (thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &c) == KERN_SUCCESS && !(info.flags & TH_FLAGS_IDLE)) {
            total += info.cpu_usage / (double)TH_USAGE_SCALE * 100.0;
        }
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, n * sizeof(thread_t));
    return (int)(total + 0.5);
}

static UIWindow *helixForegroundWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        UIWindow *w = ((UIWindowScene *)scene).keyWindow ?: ((UIWindowScene *)scene).windows.firstObject;
        if (w) return w;
    }
    return nil;
}

static void helixBuildPerfPill(void) {
    UIVisualEffect *effect;
    // Clear glass: the game shows through; a soft shadow keeps the text readable on bright scenes.
    BOOL frosted = [lcUserDefaults integerForKey:@"helix.perfOverlay.glass"] == 1;
    if (@available(iOS 26.0, *)) effect = [UIGlassEffect effectWithStyle:frosted ? UIGlassEffectStyleRegular : UIGlassEffectStyleClear];
    else effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
    helixPerfPill = [[UIVisualEffectView alloc] initWithEffect:effect];
    helixPerfPill.translatesAutoresizingMaskIntoConstraints = NO;
    helixPerfPill.userInteractionEnabled = NO;
    helixPerfPill.layer.cornerRadius = 14;
    helixPerfPill.layer.cornerCurve = kCACornerCurveContinuous;
    helixPerfPill.clipsToBounds = YES;
    helixPerfPill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    helixPerfDot = [UIView new];
    helixPerfDot.translatesAutoresizingMaskIntoConstraints = NO;
    helixPerfDot.layer.cornerRadius = 3.5;
    helixPerfLabel = [UILabel new];
    helixPerfLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightSemibold];
    helixPerfLabel.textColor = UIColor.whiteColor;
    helixPerfLabel.layer.shadowColor = UIColor.blackColor.CGColor;
    helixPerfLabel.layer.shadowOpacity = 0.6;
    helixPerfLabel.layer.shadowRadius = 2;
    helixPerfLabel.layer.shadowOffset = CGSizeMake(0, 1);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[helixPerfDot, helixPerfLabel]];
    row.spacing = 7;
    row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [helixPerfPill.contentView addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [helixPerfDot.widthAnchor constraintEqualToConstant:7],
        [helixPerfDot.heightAnchor constraintEqualToConstant:7],
        [row.leadingAnchor constraintEqualToAnchor:helixPerfPill.contentView.leadingAnchor constant:11],
        [row.trailingAnchor constraintEqualToAnchor:helixPerfPill.contentView.trailingAnchor constant:-11],
        [row.centerYAnchor constraintEqualToAnchor:helixPerfPill.contentView.centerYAnchor],
        (helixPerfHeight = [helixPerfPill.heightAnchor constraintEqualToConstant:28]),
    ]];
}

static void helixUpdatePerfPill(NSTimeInterval elapsed) {
    UIWindow *host = helixForegroundWindow();
    if (!host) return;
    if (!helixPerfPill) helixBuildPerfPill();
    if (helixPerfPill.window != host) {
        [helixPerfPill removeFromSuperview];
        [host addSubview:helixPerfPill];
        // Position from Helix (game card → Customise overlay): 0 top left, 1 top right, 2 bottom left,
        // 3 bottom right, 4 top middle, 5 bottom middle.
        NSInteger corner = [lcUserDefaults integerForKey:@"helix.perfOverlay.position"];
        BOOL bottom = corner == 2 || corner == 3 || corner == 5;
        UILayoutGuide *safe = host.safeAreaLayoutGuide;
        NSLayoutConstraint *horizontal =
            corner >= 4 ? [helixPerfPill.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor] :
            corner % 2  ? [helixPerfPill.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-10] :
                          [helixPerfPill.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:10];
        [NSLayoutConstraint activateConstraints:@[
            bottom ? [helixPerfPill.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-6]
                   : [helixPerfPill.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
            horizontal,
        ]];
    }
    [host bringSubviewToFront:helixPerfPill];   // games add their own views on top

    // Stats switched off in Helix (game card → Customise overlay): 1 FPS, 2 GPU, 4 CPU, 8 Memory, 16 Heat.
    NSInteger hidden = [lcUserDefaults integerForKey:@"helix.perfOverlay.hidden"];
    unsigned frames = atomic_exchange_explicit(&helixFrames, 0, memory_order_relaxed);
    double gpu = atomic_exchange(&helixGPUSeconds, 0.0);
    NSMutableArray *parts = [NSMutableArray array];
    if (!(hidden & 1) && frames > 0) [parts addObject:[NSString stringWithFormat:@"%d FPS", (int)(frames / elapsed + 0.5)]];
    if (!(hidden & 2) && helixGPUHooked && gpu > 0) [parts addObject:[NSString stringWithFormat:@"GPU %d%%", (int)MIN(100, gpu / elapsed * 100 + 0.5)]];
    if (!(hidden & 4)) [parts addObject:[NSString stringWithFormat:@"CPU %d%%", helixCPUPercent()]];
    if (!(hidden & 8)) [parts addObject:[NSString stringWithFormat:@"%.1f GB", helixMemoryGB()]];
    NSString *heat;
    UIColor *color;
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: heat = @"Cool"; color = UIColor.systemGreenColor; break;
        case NSProcessInfoThermalStateFair: heat = @"Warm"; color = UIColor.systemYellowColor; break;
        case NSProcessInfoThermalStateSerious: heat = @"Hot"; color = UIColor.systemOrangeColor; break;
        default: heat = @"Too hot"; color = UIColor.systemRedColor; break;
    }
    if (!(hidden & 16)) [parts addObject:heat];
    helixPerfDot.hidden = (hidden & 16) != 0;
    helixPerfDot.backgroundColor = color;
    helixPerfLastParts = parts.copy;
    helixRenderPerfText();
}

// Tap the overlay to shrink or expand it. The touch is read as UIApplication delivers it (the
// game still gets it), so it works even in games that swallow touches meant for other views.
static void helixWatchPerfTaps(void) {
    Method m = class_getInstanceMethod(UIApplication.class, @selector(sendEvent:));
    IMP original = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UIApplication *app, UIEvent *event) {
        if (event.type == UIEventTypeTouches && helixPerfPill.window && !helixPerfPill.hidden) {
            static CFAbsoluteTime downAt;
            static BOOL downInside;
            NSSet<UITouch *> *touches = event.allTouches;
            UITouch *touch = touches.count == 1 ? touches.anyObject : nil;
            CGRect hit = CGRectInset(helixPerfPill.frame, -10, -10);   // a little slack around a small target
            BOOL inside = touch && CGRectContainsPoint(hit, [touch locationInView:helixPerfPill.superview]);
            if (touch.phase == UITouchPhaseBegan) {
                downInside = inside;
                downAt = CFAbsoluteTimeGetCurrent();
            } else if (touch.phase == UITouchPhaseEnded) {
                if (downInside && inside && CFAbsoluteTimeGetCurrent() - downAt < 0.4) {
                    helixPerfCompact = !helixPerfCompact;
                    [lcUserDefaults setBool:helixPerfCompact forKey:@"helix.perfOverlay.compact"];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [UIView animateWithDuration:0.25 animations:^{ helixRenderPerfText(); [helixPerfPill.superview layoutIfNeeded]; }];
                    });
                }
                downInside = NO;
            } else if (touch.phase == UITouchPhaseCancelled || !touch) {
                downInside = NO;
            }
        }
        ((void (*)(id, SEL, UIEvent *))original)(app, @selector(sendEvent:), event);
    }));
}

static void helixStartPerfPill(NSString *app) {
    if (!app.length || ![lcUserDefaults boolForKey:[@"helix.perfOverlay." stringByAppendingString:app]]) return;
    // Hook once the game's frameworks are loaded, then refresh every second.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        static BOOL started;
        if (started) return;
        started = YES;
        helixCountFrames(NSClassFromString(@"CAMetalLayer"), @selector(nextDrawable));
        helixCountFrames(NSClassFromString(@"EAGLContext"), NSSelectorFromString(@"presentRenderbuffer:"));
        helixHookGPU();
        helixPerfCompact = [lcUserDefaults boolForKey:@"helix.perfOverlay.compact"];
        helixWatchPerfTaps();
        __block CFAbsoluteTime last = CFAbsoluteTimeGetCurrent();
        [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) helixUpdatePerfPill(now - last);
            else atomic_store(&helixFrames, 0);
            last = now;
        }];
    }];
}

static NSString* invokeAppMain(NSString *selectedApp, NSString *selectedContainer, int argc, char *argv[]) {
    NSString *appError = nil;
    if([[lcUserDefaults objectForKey:@"LCWaitForDebugger"] boolValue]) {
        sleep(100);
    }
    // Which game is running, so a JIT request from it can relaunch the same game.
    [lcUserDefaults setObject:selectedApp forKey:@"helix.running.app"];
    if (selectedContainer) [lcUserDefaults setObject:selectedContainer forKey:@"helix.running.container"];
    helixStartPerfPill(selectedApp);
    // Built-in JIT: start Helix's helper as the debugger and wait for it to attach.
    NSString *jitError = helixStartBuiltInJIT();
    if (jitError) return jitError;
    if (!LCSharedUtils.certificatePassword && !isSideStore) {
#if !TARGET_OS_SIMULATOR
        if(@available(iOS 26.0 ,*))  {
            return @"JITLess mode is required since iOS 26. Please set it up in settings. \nPlease go to Helix settings -> tap \"Import Certificate from SideStore\" / \"Import Certificate\"";
        }
#endif
        // First of all, let's check if we have JIT
        for (int i = 0; i < 10 && !checkJITEnabled(); i++) {
            usleep(1000*100);
        }
        if (!checkJITEnabled()) {
            appError = @"JIT was not enabled. If you want to use Helix without JIT, setup JITLess mode in settings.";
            return appError;
        }
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docPath = [NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")];
    
    NSURL *appGroupFolder = nil;
    
    NSString *bundlePath = 0;
    if(!isSideStore) {
        bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", docPath, selectedApp];
    } else if (isLiveProcess) {
        bundlePath = [[NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Frameworks/SideStoreApp.framework"] path];
    } else {
        bundlePath = [[NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Frameworks/SideStoreApp.framework"] path];
    }
    

    guestAppInfo = [NSDictionary dictionaryWithContentsOfFile:[NSString stringWithFormat:@"%@/LCAppInfo.plist", bundlePath]];

    // not found locally, let's look for the app in shared folder
    if(!guestAppInfo) {
        NSURL *appGroupPath = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
        appGroupFolder = [appGroupPath URLByAppendingPathComponent:@"LiveContainer"];
        bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", appGroupFolder.path, selectedApp];
        guestAppInfo = [NSDictionary dictionaryWithContentsOfFile:[NSString stringWithFormat:@"%@/LCAppInfo.plist", bundlePath]];
        isSharedBundle = true;
    }
    
    if(!guestAppInfo) {
        return @"App bundle not found! Unable to read LCAppInfo.plist.";
    }
    
    if([guestAppInfo[@"doUseLCBundleId"] boolValue] ) {
        NSMutableDictionary* infoPlist = [NSMutableDictionary dictionaryWithContentsOfFile:[NSString stringWithFormat:@"%@/Info.plist", bundlePath]];
        CFErrorRef error = NULL;
        void* taskSelf = SecTaskCreateFromSelf(NULL);
        CFTypeRef value = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("application-identifier"), &error);
        CFRelease(taskSelf);
        if (value) {
            NSString *entStr = (__bridge NSString *)value;
            CFRelease(value);
            NSRange dotRange = [entStr rangeOfString:@"."];
            if (dotRange.location != NSNotFound) {
                NSString *expectedBundleId = [entStr substringFromIndex:dotRange.location + 1];
                if(![infoPlist[@"CFBundleIdentifier"] isEqualToString:expectedBundleId]) {
                    infoPlist[@"CFBundleIdentifier"] = expectedBundleId;
                    [infoPlist writeBinToFile:[NSString stringWithFormat:@"%@/Info.plist", bundlePath] atomically:YES];
                }
            }
        }
    }
    
    NSBundle *appBundle = [[NSBundle alloc] initWithPathForMainBundle:bundlePath];
    
    if(!appBundle) {
        return @"App not found";
    }
    
    // find container in Info.plist
    NSString* dataUUID = selectedContainer;
    if(!dataUUID) {
        dataUUID = guestAppInfo[@"LCDataUUID"];
    }

    if(dataUUID == nil) {
        return @"Container not found!";
    }
    
    if(isLiveProcess && !isSideStore) {
        lcAppUrlScheme = [lcUserDefaults stringForKey:@"hostUrlScheme"];
        [lcUserDefaults removeObjectForKey:@"hostUrlScheme"];
    }
    
    NSError *error;

    // Setup tweak loader
    NSString *tweakFolder = nil;
    if (isSharedBundle) {
        tweakFolder = [appGroupFolder.path  stringByAppendingPathComponent:@"Tweaks"];
    } else {
        tweakFolder = [docPath stringByAppendingPathComponent:@"Tweaks"];
    }
    setenv("LC_GLOBAL_TWEAKS_FOLDER", tweakFolder.UTF8String, 1);

    // Update TweakLoader symlink
    NSString *tweakLoaderPath = [tweakFolder stringByAppendingPathComponent:@"TweakLoader.dylib"];
    if (![fm fileExistsAtPath:tweakLoaderPath]) {
        remove(tweakLoaderPath.UTF8String);
        NSString *bundlePath = NSBundle.mainBundle.bundlePath;
        if([bundlePath hasSuffix:@"PlugIns/LiveProcess.appex"]) {
            // traverse back to LiveContainer.app
            bundlePath = bundlePath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
        }
        NSString *target = [bundlePath stringByAppendingPathComponent:@"Frameworks/TweakLoader.dylib"];
        symlink(target.UTF8String, tweakLoaderPath.UTF8String);
    }

    // If JIT is enabled, bypass library validation so we can load arbitrary binaries
    bool isJitEnabled = checkJITEnabled();
    if (isJitEnabled) {
        init_bypassDyldLibValidation();
    }

    // Locate dyld image name address
    const char **path = _CFGetProcessPath();
    const char *oldPath = *path;
    
    // Overwrite @executable_path
    const char *appExecPath = appBundle.executablePath.fileSystemRepresentation;
    *path = appExecPath;
    overwriteExecPath(appExecPath);
    
    // Overwrite NSUserDefaults
    if([guestAppInfo[@"doUseLCBundleId"] boolValue]) {
        lcGuestAppId = guestAppInfo[@"LCOrignalBundleIdentifier"];
    } else {
        lcGuestAppId = appBundle.bundleIdentifier;
        
    }

    // Overwrite home and tmp path
    NSString *newHomePath = nil;
    NSArray<NSDictionary*>* containers = guestAppInfo[@"LCContainers"];
    NSURL* bookmarkURL = nil;

    // see if the container contains a bookmark. if so, resolve it and report error upon failure.
    if(containers && [containers isKindOfClass:NSArray.class]) {
        for(NSDictionary* container in containers){
            if(![container isKindOfClass:NSDictionary.class]) {
                continue;
            }
            if([container[@"folderName"] isEqualToString:dataUUID]) {
                NSData* bookmarkData = container[@"bookmarkData"];
                if(bookmarkData && [bookmarkData isKindOfClass:NSData.class]) {
                    // we will be killed by watchdog before timedout, so we set this error beforehand.
                    [lcUserDefaults setObject:@"Bookmark resolution timed out. Is the data storage offline?" forKey:@"error"];
                    NSError* err = nil;
                    BOOL isStale = false;
                    bookmarkURL = [NSURL URLByResolvingBookmarkData:bookmarkData options:0 relativeToURL:nil bookmarkDataIsStale:&isStale error:&err];
                    bool access = [bookmarkURL startAccessingSecurityScopedResource];
                    if(!bookmarkURL || !access) {
                        return [@"Bookmark resolution failed or unable to access the container. You might need to readd the data storage. %@" stringByAppendingString:err.localizedDescription];
                    }
                    [lcUserDefaults removeObjectForKey:@"error"];
                }
                break;
            }
        }
    }
    
    if(isSideStore) {
        if(isLiveProcess) {
            newHomePath = [lcUserDefaults stringForKey:@"specifiedSideStoreContainerPath"];;
            [lcUserDefaults removeObjectForKey:@"specifiedSideStoreContainerPath"];
        } else {
            newHomePath = [docPath stringByAppendingPathComponent:@"SideStore"];
        }
    } else if (bookmarkURL) {
        newHomePath = bookmarkURL.path;
    } else if(isSharedBundle) {
        newHomePath = [NSString stringWithFormat:@"%@/Data/Application/%@", appGroupFolder.path, dataUUID];
        
    } else {
        newHomePath = [NSString stringWithFormat:@"%@/Data/Application/%@", docPath, dataUUID];
    }
    
    
    NSString *newTmpPath = [newHomePath stringByAppendingPathComponent:@"tmp"];
    remove(newTmpPath.UTF8String);
    symlink(getenv("TMPDIR"), newTmpPath.UTF8String);
    
    if([guestAppInfo[@"doSymlinkInbox"] boolValue]) {
        NSString* inboxSymlinkPath = [NSString stringWithFormat:@"%s/%@-Inbox", getenv("TMPDIR"), [appBundle bundleIdentifier]];
        NSString* inboxPath = [newHomePath stringByAppendingPathComponent:@"Inbox"];
        
        if (![fm fileExistsAtPath:inboxPath]) {
            [fm createDirectoryAtPath:inboxPath withIntermediateDirectories:YES attributes:nil error:&error];
        }
        if([fm fileExistsAtPath:inboxSymlinkPath]) {
            NSString* fileType = [fm attributesOfItemAtPath:inboxSymlinkPath error:&error][NSFileType];
            if(fileType == NSFileTypeDirectory) {
                NSArray* contents = [fm contentsOfDirectoryAtPath:inboxSymlinkPath error:&error];
                for(NSString* content in contents) {
                    [fm moveItemAtPath:[inboxSymlinkPath stringByAppendingPathComponent:content] toPath:[inboxPath stringByAppendingPathComponent:content] error:&error];
                }
                [fm removeItemAtPath:inboxSymlinkPath error:&error];
            }
        }
        

        symlink(inboxPath.UTF8String, inboxSymlinkPath.UTF8String);
    } else {
        NSString* inboxSymlinkPath = [NSString stringWithFormat:@"%s/%@-Inbox", getenv("TMPDIR"), [appBundle bundleIdentifier]];
        NSDictionary* targetAttribute = [fm attributesOfItemAtPath:inboxSymlinkPath error:&error];
        if(targetAttribute) {
            if(targetAttribute[NSFileType] == NSFileTypeSymbolicLink) {
                [fm removeItemAtPath:inboxSymlinkPath error:&error];
            }
        }

    }
    
    setenv("CFFIXED_USER_HOME", newHomePath.UTF8String, 1);
    setenv("HOME", newHomePath.UTF8String, 1);
    // we don't change TMP's env in case some apps clear cache by directly deleting the tmp folder,
    // which if symlinked, the new tmp cannot be recreated (#1040, #1125) or the app may camplain about the tmp folder being a symlimk (#884)

    // Setup directories
    NSArray *dirList = @[@"Library/Caches", @"Library/Cookies", @"Documents", @"SystemData"];
    for (NSString *dir in dirList) {
        NSString *dirPath = [newHomePath stringByAppendingPathComponent:dir];
        [fm createDirectoryAtPath:dirPath withIntermediateDirectories:YES attributes:nil error:nil];
    }
    
    NSString* containerInfoPath = [newHomePath stringByAppendingPathComponent:@"LCContainerInfo.plist"];
    guestContainerInfo = [NSDictionary dictionaryWithContentsOfFile:containerInfoPath];
    
    [LCSharedUtils setContainerUsingByLC:lcAppUrlScheme folderName:dataUUID auditToken:0];

    // Overwrite NSBundle
    overwriteMainNSBundle(appBundle);

    // Overwrite CFBundle
    overwriteMainCFBundle();

    // Overwrite executable info
    if(!appBundle.executablePath) {
        return @"App's executable path not found. Please try force re-signing or reinstalling this app.";
    }

    NSMutableArray<NSString *> *objcArgv = NSProcessInfo.processInfo.arguments.mutableCopy;
    objcArgv[0] = appBundle.executablePath;
    [NSProcessInfo.processInfo performSelector:@selector(setArguments:) withObject:objcArgv];
    NSProcessInfo.processInfo.processName = appBundle.infoDictionary[@"CFBundleExecutable"];
    *_CFGetProgname() = NSProcessInfo.processInfo.processName.UTF8String;
    Class swiftNSProcessInfo = NSClassFromString(@"_NSSwiftProcessInfo");
    if(swiftNSProcessInfo) {
        // Swizzle the arguments method to return the ObjC arguments
        SEL selector = @selector(arguments);
        method_setImplementation(class_getInstanceMethod(swiftNSProcessInfo, selector), class_getMethodImplementation(NSProcessInfo.class, selector));
    }
    
    // hook NSUserDefault before running libraries' initializers
    NUDGuestHooksInit();
    if ([guestAppInfo[@"helperProcessesSupport"] boolValue]) {
        NSExtensionGuestHooksInit(appBundle.bundleURL, [NSURL fileURLWithPath:newHomePath isDirectory:YES]);
    }
    if(!isSideStore) {
        SecItemGuestHooksInit();
        NSFMGuestHooksInit();
        initDead10ccFix();
    }
    if(isLiveProcess) {
        NSURLSCGuestHooksInit();
    }
    // ignore setting handler from guest app
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, NSSetUncaughtExceptionHandler, hook_do_nothing, nil);
    
    BOOL hookDlopen = !isSideStore && !isSharedBundle && LCSharedUtils.certificatePassword && isLiveProcess;
    DyldHooksInit([guestAppInfo[@"hideLiveContainer"] boolValue], hookDlopen, [guestAppInfo[@"spoofSDKVersion"] unsignedIntValue]);
    
    if([guestContainerInfo[@"spoofIdentifierForVendor"] boolValue]) {
        NSString* idForVendorStr = guestContainerInfo[@"spoofedIdentifierForVendor"];
        if([idForVendorStr isKindOfClass:NSString.class]) {
            NSUUID* idForVendorUUID = [[NSUUID UUID] initWithUUIDString:idForVendorStr];
            if(idForVendorUUID) {
                IDFVHookInit(idForVendorUUID);
            }
        }
    }
    
    bool is32bit = [guestAppInfo[@"is32bit"] boolValue];
    if(is32bit) {
        [lcUserDefaults removeObjectForKey:@"LC32BitTranslationLayerLogFile"];
        if (!isJitEnabled) {
            return @"JIT is required to run 32-bit apps.";
        }
        
        NSString *selected32BitLayer = guestAppInfo[@"selected32BitEmulator"] ?: [lcSharedDefaults stringForKey:@"LCSelected32BitEmulator"];
        if(selected32BitLayer.length == 0) {
            appError = @"No 32-bit emulator selected";
            NSLog(@"[LCBootstrap] %@", appError);
            *path = oldPath;
            return appError;
        }
        NSBundle *selected32bitLayerBundle = [NSBundle bundleWithPath:[NSString stringWithFormat:@"%@/Applications/%@", docPath, selected32BitLayer]];
        if(!selected32bitLayerBundle) {
            selected32bitLayerBundle = [NSBundle bundleWithPath:[NSString stringWithFormat:@"%@/Applications/%@", appGroupFolder.path, selected32BitLayer]];
        }
        if(!selected32bitLayerBundle) {
            appError = @"The specified 32-bit emulator app is not found";
            NSLog(@"[LCBootstrap] %@", appError);
            *path = oldPath;
            return appError;
        }
        // maybe need to save selected32bitLayerBundle to static variable?
        appExecPath = strdup(selected32bitLayerBundle.executablePath.UTF8String);
        overwriteExecPath(appExecPath);
    }
    if(![guestAppInfo[@"dontInjectTweakLoader"] boolValue]) {
        tweakLoaderLoaded = true;
    }
    
    // Preload executable to bypass RT_NOLOAD
    appMainImageIndex = _dyld_image_count();
    __block void *appHandle = 0;
    void (^dlopenBlock)(void) = ^{
        appHandle = dlopen_nolock(appExecPath, RTLD_LAZY|RTLD_GLOBAL|RTLD_FIRST);
    };
    
    BOOL is27up = false;
    if(@available(iOS 27, *)) { is27up = true; }
    if(is27up && [guestAppInfo[@"segCountMismatch"] boolValue]) {
        bypass_linkedit_checks(dlopenBlock);
    } else {
        dlopenBlock();
    }

    appExecutableHandle = appHandle;
    const char *dlerr = dlerror();
    
    if (!appHandle || (uint64_t)appHandle > 0xf00000000000) {
        if (dlerr) {
            appError = @(dlerr);
        } else {
            appError = @"dlopen: an unknown error occurred";
        }
        NSLog(@"[LCBootstrap] %@", appError);
        *path = oldPath;
        return appError;
    }
    
    if([guestAppInfo[@"dontInjectTweakLoader"] boolValue] && ![guestAppInfo[@"dontLoadTweakLoader"] boolValue]) {
        tweakLoaderLoaded = true;
        if([guestAppInfo[@"hideLiveContainer"] boolValue]) {
            dlopen([lcMainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/TweakLoader.dylib"].UTF8String, RTLD_LAZY|RTLD_GLOBAL);
        } else {
            dlopen("@loader_path/../TweakLoader.dylib", RTLD_LAZY|RTLD_GLOBAL);
        }
    }
    
    if(isSideStore) {
        tweakLoaderLoaded = true;
        dlopen([lcMainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/TweakLoader.dylib"].UTF8String, RTLD_LAZY|RTLD_GLOBAL);
    }
    
    if(sideStoreExist) {
        if (!isLiveProcess && (isSideStore || ![guestAppInfo[@"dontInjectTweakLoader"] boolValue])) {
            dlopen([lcMainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/SideStoreSupport.framework/SideStoreSupport"].UTF8String, RTLD_LAZY);
        } else if (isLiveProcess && isSideStore) {
            dlopen([lcMainBundle.bundlePath stringByAppendingPathComponent:@"../../Frameworks/SideStoreSupport.framework/SideStoreSupport"].UTF8String, RTLD_LAZY);
        }
    }
    
    // Fix dynamic properties of some apps
    [NSUserDefaults performSelector:@selector(initialize)];

    // Attempt to load the bundle. 32-bit bundle will always fail because of 32-bit main executable, so ignore it
    if (!is32bit && ![appBundle loadAndReturnError:&error]) {
        appError = error.localizedDescription;
        NSLog(@"[LCBootstrap] loading bundle failed: %@", error);
        *path = oldPath;
        return appError;
    }
    NSLog(@"[LCBootstrap] loaded bundle");

    // Find main()
    appMain = getAppEntryPoint(appHandle);
    if (!appMain) {
        appError = @"Could not find the main entry point";
        NSLog(@"[LCBootstrap] %@", appError);
        *path = oldPath;
        return appError;
    }

    // Helix launch options: environment variables, language and extra arguments, set just before the app starts.
    NSDictionary *helixEnv = guestAppInfo[@"helixEnv"];
    if ([helixEnv isKindOfClass:NSDictionary.class]) {
        for (NSString *key in helixEnv) {
            id value = helixEnv[key];
            if ([key isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class]) setenv(key.UTF8String, [value UTF8String], 1);
        }
    }
    NSMutableDictionary *helixArgDomain = [NSMutableDictionary dictionary];
    NSString *helixLanguage = guestAppInfo[@"helixLanguage"];
    if ([helixLanguage isKindOfClass:NSString.class] && helixLanguage.length) {
        helixArgDomain[@"AppleLanguages"] = @[helixLanguage];
    }
    NSArray *helixArgs = guestAppInfo[@"helixArgs"];
    if (![helixArgs isKindOfClass:NSArray.class]) helixArgs = @[];
    for (NSUInteger i = 0; i + 1 < helixArgs.count; i++) {
        NSString *a = helixArgs[i];
        if ([a isKindOfClass:NSString.class] && [a hasPrefix:@"-"] && a.length > 1) helixArgDomain[[a substringFromIndex:1]] = helixArgs[i + 1];
    }
    if (helixArgDomain.count) {
        NSMutableDictionary *domain = [[NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
        [domain addEntriesFromDictionary:helixArgDomain];
        [NSUserDefaults.standardUserDefaults setVolatileDomain:domain forName:NSArgumentDomain];
    }
    if (helixArgs.count && !is32bit) {
        char **newArgv = calloc(argc + helixArgs.count + 1, sizeof(char *));
        for (int i = 0; i < argc; i++) newArgv[i] = argv[i];
        int n = argc;
        for (NSString *a in helixArgs) if ([a isKindOfClass:NSString.class]) newArgv[n++] = strdup(a.UTF8String);
        newArgv[n] = NULL;
        argv = newArgv;
        argc = n;
    }

    // Go!
    NSLog(@"[LCBootstrap] jumping to main %p", appMain);
    int ret;
    if(!is32bit) {
        argv[0] = (char *)appExecPath;
        ret = appMain(argc, argv, environ);
    } else {
        char *argv32[] = {(char*)appExecPath, (char*)*path, NULL};
        ret = appMain(sizeof(argv32)/sizeof(*argv32) - 1, argv32, environ);
    }
    return [NSString stringWithFormat:@"App returned from its main function with code %d.", ret];
}

static void exceptionHandler(NSException *exception) {
    NSString *error = [NSString stringWithFormat:@"%@\nCall stack: %@", exception.reason, exception.callStackSymbols];
    if(isLiveProcess) {
        NSExtensionContext *context = [NSClassFromString(@"LiveProcessHandler") extensionContext];
        [context cancelRequestWithError:[NSError errorWithDomain:@"LiveProcess" code:1 userInfo:@{NSLocalizedDescriptionKey: error}]];
    } else {
        [lcUserDefaults setObject:error forKey:@"error"];
    }
}

// MARK: - Helix usage recorder
//
// Runs inside the app's own process (full screen and multitask), because Helix's interface isn't running there.
// One reading a minute on a low-priority background queue, written to a tiny per-session file Helix reads later.

static dispatch_source_t helixUsageTimer;
static dispatch_source_t helixMemoryPressure;
static dispatch_queue_t helixUsageQueue;
static NSMutableDictionary *helixUsageSession;
static NSString *helixUsageFile;
static int helixCrashFd = -1;

static void HelixWriteSessionLocked(void) {
    helixUsageSession[@"end"] = NSDate.date;
    [helixUsageSession writeToFile:helixUsageFile atomically:YES];
}

// Only async-signal-safe calls here: write the signal's name to a file opened in advance, then let the default action run.
static void HelixCrashSignal(int sig) {
    if (helixCrashFd >= 0) {
        const char *name = sig == SIGSEGV ? "SIGSEGV" : sig == SIGBUS ? "SIGBUS" : sig == SIGILL ? "SIGILL" : sig == SIGFPE ? "SIGFPE" : "signal";
        write(helixCrashFd, name, strlen(name));
        close(helixCrashFd);
        helixCrashFd = -1;
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static NSInteger HelixThermalIndex(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return 0;
        case NSProcessInfoThermalStateFair: return 1;
        case NSProcessInfoThermalStateSerious: return 2;
        default: return 3;
    }
}

static void HelixStartUsageRecorder(NSString *appKey) {
    id flag = [lcSharedDefaults objectForKey:@"helix.recordUsage"] ?: [lcUserDefaults objectForKey:@"helix.recordUsage"];
    if (flag && ![flag boolValue]) return;
    NSString *root = lcAppGroupPath.length ? lcAppGroupPath : [NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")];
    NSString *dir = [root stringByAppendingPathComponent:@"Helix/Usage"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *uuid = NSUUID.UUID.UUIDString;
    helixUsageFile = [dir stringByAppendingPathComponent:[uuid stringByAppendingString:@".plist"]];
    NSDate *start = NSDate.date;
    helixUsageSession = [@{
        @"id": uuid, @"appKey": appKey, @"start": start, @"end": start,
        @"startBattery": @(-1), @"endBattery": @(-1), @"charged": @NO,
        @"maxThermal": @(HelixThermalIndex()), @"warmSeconds": @0,
        @"minFreeMB": @(os_proc_available_memory() / 1048576)
    } mutableCopy];

    dispatch_queue_t queue = dispatch_queue_create("helix.usage", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_BACKGROUND, 0));
    helixUsageQueue = queue;

    // Crash marker: an empty file now, the signal's name if the app crashes. Abort (exceptions) is already reported by the launcher.
    NSString *crashPath = [[helixUsageFile stringByDeletingPathExtension] stringByAppendingPathExtension:@"crash"];
    helixCrashFd = open(crashPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    int crashSignals[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE };
    for (int i = 0; i < 4; i++) signal(crashSignals[i], HelixCrashSignal);

    // iOS warns before it closes an app for memory. Note when, so Helix can explain the closing afterwards. Costs nothing until it fires.
    helixMemoryPressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0, DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, queue);
    dispatch_source_set_event_handler(helixMemoryPressure, ^{
        helixUsageSession[@"memoryWarning"] = NSDate.date;
        helixUsageSession[@"lastFreeMB"] = @(os_proc_available_memory() / 1048576);
        HelixWriteSessionLocked();
    });
    dispatch_resume(helixMemoryPressure);

    // Closing an app from the app switcher happens in the background; a memory kill happens in front of you.
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidEnterBackgroundNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(queue, ^{ helixUsageSession[@"inBackground"] = @YES; HelixWriteSessionLocked(); });
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationWillEnterForegroundNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(queue, ^{ helixUsageSession[@"inBackground"] = @NO; HelixWriteSessionLocked(); });
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationWillTerminateNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_sync(queue, ^{ helixUsageSession[@"cleanExit"] = @YES; HelixWriteSessionLocked(); });
    }];
    helixUsageTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    // First reading after 3 s (to catch the starting battery level), then once a minute with generous leeway so iOS can batch it.
    dispatch_source_set_timer(helixUsageTimer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), 60 * NSEC_PER_SEC, 20 * NSEC_PER_SEC);
    __block NSDate *lastTick = start;
    dispatch_source_set_event_handler(helixUsageTimer, ^{
        // Battery state is read on the main queue, which the app keeps running; everything else stays here.
        dispatch_async(dispatch_get_main_queue(), ^{
            UIDevice *device = UIDevice.currentDevice;
            if (!device.batteryMonitoringEnabled) device.batteryMonitoringEnabled = YES;
            float level = device.batteryLevel;
            UIDeviceBatteryState state = device.batteryState;
            dispatch_async(queue, ^{
                NSDate *now = NSDate.date;
                NSInteger pct = level < 0 ? -1 : (NSInteger)lroundf(level * 100);
                NSInteger thermal = HelixThermalIndex();
                NSMutableDictionary *d = helixUsageSession;
                if ([d[@"startBattery"] integerValue] < 0) d[@"startBattery"] = @(pct);
                d[@"endBattery"] = @(pct);
                d[@"end"] = now;
                if (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull) d[@"charged"] = @YES;
                d[@"maxThermal"] = @(MAX([d[@"maxThermal"] integerValue], thermal));
                if (thermal >= 1) d[@"warmSeconds"] = @([d[@"warmSeconds"] doubleValue] + [now timeIntervalSinceDate:lastTick]);
                NSInteger freeNow = (NSInteger)(os_proc_available_memory() / 1048576);
                d[@"minFreeMB"] = @(MIN([d[@"minFreeMB"] integerValue], freeNow));
                d[@"lastFreeMB"] = @(freeNow);
                lastTick = now;
                [d writeToFile:helixUsageFile atomically:YES];
            });
        });
    });
    dispatch_resume(helixUsageTimer);
}

int LiveContainerMain(int argc, char *argv[]) {
    lcMainBundle = [NSBundle mainBundle];
    lcUserDefaults = NSUserDefaults.standardUserDefaults;
    
    lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName: [LCSharedUtils appGroupID]];
    lcAppUrlScheme = NSBundle.mainBundle.infoDictionary[@"CFBundleURLTypes"][0][@"CFBundleURLSchemes"][0];
    lcAppGroupPath = [[NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[NSClassFromString(@"LCSharedUtils") appGroupID]] path];
    isLiveProcess = [lcAppUrlScheme isEqualToString:@"liveprocess"];
    setenv("LC_HOME_PATH", getenv("HOME"), 0);

    NSString *selectedApp = [lcUserDefaults stringForKey:@"selected"];
    NSString *selectedContainer = [lcUserDefaults stringForKey:@"selectedContainer"];
    // Helix: a launch request is only good for a minute. An old one (from a launch that never happened) would otherwise
    // open a game the next time you open Helix.
    NSDate *selectedDate = [lcUserDefaults objectForKey:@"helix.selectedDate"];
    if (selectedApp && !isLiveProcess && [selectedDate isKindOfClass:NSDate.class] && [selectedDate timeIntervalSinceNow] < -60) {
        [lcUserDefaults removeObjectForKey:@"selected"];
        [lcUserDefaults removeObjectForKey:@"selectedContainer"];
        [lcUserDefaults removeObjectForKey:@"launchAppUrlScheme"];
        selectedApp = nil;
        selectedContainer = nil;
    }
    [lcUserDefaults removeObjectForKey:@"helix.selectedDate"];
    NSString *launchUrl = nil;
    do {
        if(selectedApp) {
            launchUrl = [lcUserDefaults stringForKey:@"launchAppUrlScheme"];
            break;
        }
        // check launch task in shared defaults
        NSString* scheemFromLaunchExtension = [lcSharedDefaults stringForKey:@"LCLaunchExtensionScheme"];
        if(![scheemFromLaunchExtension isEqualToString:lcAppUrlScheme]) break;
        NSString* selectedAppFromLaunchExtension = [lcSharedDefaults stringForKey:@"LCLaunchExtensionBundleID"];
        if(!selectedAppFromLaunchExtension) break;
        NSDate* launchDate = [lcSharedDefaults objectForKey:@"LCLaunchExtensionLaunchDate"];
        NSTimeInterval secondsSinceDate = [launchDate timeIntervalSinceNow];
        if (secondsSinceDate >= 0 || secondsSinceDate < -15.0) break;   // Helix: 3 s was too short for a cold start on a busy phone
        
        selectedApp = selectedAppFromLaunchExtension;
        selectedContainer = [lcSharedDefaults stringForKey:@"LCLaunchExtensionContainerName"];
        launchUrl = [lcSharedDefaults stringForKey:@"LCLaunchExtensionLaunchURL"];
        
        [lcSharedDefaults removeObjectForKey:@"LCLaunchExtensionBundleID"];
        if (selectedContainer) [lcSharedDefaults removeObjectForKey:@"LCLaunchExtensionContainerName"];
        if (launchUrl) [lcSharedDefaults removeObjectForKey:@"LCLaunchExtensionLaunchURL"];
    } while (0);
    
    NSString* lastLaunchDataUUID;
    if(!isLiveProcess) {
        lastLaunchDataUUID = [lcUserDefaults objectForKey:@"lastLaunchDataUUID"];
    } else {
        lastLaunchDataUUID = selectedContainer;
    }
    
    // we put all files in app group after fixing 0xdead10cc. This call is here in case user upgraded lc with app's data in private Library/SharedDocuments
    [LCSharedUtils moveSharedAppFolderBack];
    
    if(lastLaunchDataUUID) {
        NSString* lastLaunchType = [lcUserDefaults objectForKey:@"lastLaunchType"];
        NSString* preferencesTo;
        if([lastLaunchType isEqualToString:@"Shared"]) {
            preferencesTo = [LCSharedUtils.appGroupPath.path stringByAppendingPathComponent:[NSString stringWithFormat:@"LiveContainer/Data/Application/%@/Library/Preferences", lastLaunchDataUUID]];
        } else {
            NSString *docPath = [NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")];
            preferencesTo = [docPath stringByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@/Library/Preferences", lastLaunchDataUUID]];
        }
        // recover preferences
        // this is not needed anymore, it's here for backward competability
        [LCSharedUtils dumpPreferenceToPath:preferencesTo dataUUID:lastLaunchDataUUID];
        if(!isLiveProcess) {
            [lcUserDefaults removeObjectForKey:@"lastLaunchDataUUID"];
            [lcUserDefaults removeObjectForKey:@"lastLaunchType"];
        }
    }
    // in case some weird apps remove the tmp folder
    [NSFileManager.defaultManager createDirectoryAtPath:@(getenv("TMPDIR")) withIntermediateDirectories:YES attributes:nil error:nil];
    
    if([selectedApp isEqualToString:@"ui"]) {
        selectedApp = nil;
        [lcUserDefaults removeObjectForKey:@"selected"];
        [lcUserDefaults removeObjectForKey:@"selectedContainer"];
    }
    
    if(isLiveProcess) {
        sideStoreExist = [NSFileManager.defaultManager fileExistsAtPath:[lcMainBundle.bundlePath stringByAppendingPathComponent:@"../../Frameworks/SideStoreApp.framework"]];
    } else {
        sideStoreExist = [NSFileManager.defaultManager fileExistsAtPath:[lcMainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/SideStoreApp.framework"]];
    }

    if([lcUserDefaults boolForKey:@"LCOpenSideStore"] || [selectedApp isEqualToString:@"builtinSideStore"]) {
        if(sideStoreExist) {
            isSideStore = true;
        } else {
            [lcUserDefaults setBool:NO forKey:@"LCOpenSideStore"];
        }
    }
    
    if(selectedApp && !isSideStore && !selectedContainer) {
        selectedContainer = [LCSharedUtils findDefaultContainerWithBundleId:selectedApp];
    }
    NSString* runningLC = [LCSharedUtils getContainerUsingLCSchemeWithFolderName:selectedContainer];
    // if another instance is running, we just switch to that one, these should be called after uiapplication initialized
    // however if the running lc is liveprocess and current lc is livecontainer1 we just continue
    if(selectedApp && runningLC) {
        [lcUserDefaults removeObjectForKey:@"selected"];
        [lcUserDefaults removeObjectForKey:@"selectedContainer"];
        
        if([runningLC hasSuffix:@"liveprocess"]) {
            runningLC = runningLC.stringByDeletingPathExtension;
        }
        
        NSString* selectedAppBackUp = selectedApp;
        selectedApp = nil;
        dispatch_time_t delay = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC));
        dispatch_after(delay, dispatch_get_main_queue(), ^{
            // Base64 encode the data
            NSString* urlStr;
            if(selectedContainer) {
                urlStr = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=%@&container-folder-name=%@", runningLC, selectedAppBackUp, selectedContainer];
            } else {
                urlStr = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=%@", runningLC, selectedAppBackUp];
            }
            
            NSURL* url = [NSURL URLWithString:urlStr];
            if([[NSClassFromString(@"UIApplication") sharedApplication] canOpenURL:url]){
                [[NSClassFromString(@"UIApplication") sharedApplication] openURL:url options:@{} completionHandler:nil];
                
                NSString *launchUrl = [lcUserDefaults stringForKey:@"launchAppUrlScheme"];
                // also pass url scheme to another lc
                if(launchUrl) {
                    [lcUserDefaults removeObjectForKey:@"launchAppUrlScheme"];

                    // Base64 encode the data
                    NSData *data = [launchUrl dataUsingEncoding:NSUTF8StringEncoding];
                    NSString *encodedUrl = [data base64EncodedStringWithOptions:0];
                    
                    NSString* finalUrl = [NSString stringWithFormat:@"%@://open-url?url=%@", runningLC, encodedUrl];
                    NSURL* url = [NSURL URLWithString: finalUrl];
                    
                    [[NSClassFromString(@"UIApplication") sharedApplication] openURL:url options:@{} completionHandler:nil];

                }
            }
        });

    }
    NSSetUncaughtExceptionHandler(&exceptionHandler);
    if (selectedApp || isSideStore) {
        [lcUserDefaults removeObjectForKey:@"selected"];
        [lcUserDefaults removeObjectForKey:@"selectedContainer"];
        if(launchUrl) {
            lcLaunchURL = launchUrl;
            [lcUserDefaults removeObjectForKey:@"launchAppUrlScheme"];
        }
        if (selectedApp && !isSideStore) HelixStartUsageRecorder(selectedApp);
        NSString *appError = invokeAppMain(selectedApp, selectedContainer, argc, argv);
        if (appError) {
            if(isLiveProcess) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(100 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    NSExtensionContext *context = [NSClassFromString(@"LiveProcessHandler") extensionContext];
                    [context cancelRequestWithError:[NSError errorWithDomain:@"LiveProcess" code:1 userInfo:@{NSLocalizedDescriptionKey: appError}]];
                    exit(1);
                });
                // spin and wait for iOS to terminate
                CFRunLoopRun();
            } else {
                [lcUserDefaults setObject:appError forKey:@"error"];
                // potentially unrecovable state, exit now
                return 1;
            }
        }
    }
    
    if(isLiveProcess) {
        NSLog(@"LiveProcess should not launch lcui!");
        return 0;
    }
    
    // put back cookies
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *libraryURL = [fm URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;;
    NSURL *cookies2URL = [libraryURL URLByAppendingPathComponent:@"Cookies2"];
    
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:cookies2URL.path isDirectory:&isDir] && isDir) {
        NSError *error = nil;
        NSURL *cookiesURL  = [libraryURL URLByAppendingPathComponent:@"Cookies"];
        // Remove old Caches folder if exists
        if ([fm fileExistsAtPath:cookiesURL.path]) {
            if ([fm removeItemAtURL:cookiesURL error:&error]) {
                [fm moveItemAtURL:cookies2URL toURL:cookiesURL error:&error];
            } else{
                NSLog(@"Failed to remove old Cookies folder: %@", error);
            }
        }
    }
    
    void *LiveContainerSwiftUIHandle = dlopen("@executable_path/Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI", RTLD_LAZY);
    NSCAssert(LiveContainerSwiftUIHandle, @"%s", dlerror());
    
    if(sideStoreExist) {
        void* sideStoreHandle = dlopen("@executable_path/Frameworks/SideStoreSupport.framework/SideStoreSupport", RTLD_LAZY);
    }

    if ([lcUserDefaults boolForKey:@"LCLoadTweaksToSelf"]) {
        NSString *tweakFolder = nil;
        if (isSharedBundle) {
            NSURL *appGroupPath = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
            tweakFolder = [appGroupPath.path stringByAppendingPathComponent:@"LiveContainer/Tweaks"];
        } else {
            NSString *docPath = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject.path;
            tweakFolder = [docPath stringByAppendingPathComponent:@"Tweaks"];
        }
        setenv("LC_GLOBAL_TWEAKS_FOLDER", tweakFolder.UTF8String, 1);
#if TARGET_OS_MACCATALYST || TARGET_OS_SIMULATOR
        extern void DyldHookLoadableIntoProcess(void);
        DyldHookLoadableIntoProcess();
#endif
        dlopen("@executable_path/Frameworks/TweakLoader.dylib", RTLD_LAZY);
    }

    int (*LiveContainerSwiftUIMain)(void) = dlsym(LiveContainerSwiftUIHandle, "main");
    return LiveContainerSwiftUIMain();

}
