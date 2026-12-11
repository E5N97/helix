//
//  LCSharedUtils+Helix.m
//  Helix
//

#import "LCSharedUtils+Helix.h"
#import "../../LiveContainer/utils.h"

extern NSUserDefaults *lcUserDefaults;
extern BOOL helixJITHelperIsRunning(void);
extern BOOL helixReattachJIT(NSData *script);

@implementation LCSharedUtils (Helix)

+ (NSString *)helixPairingPath {
    const char *home = getenv("LC_HOME_PATH");
    NSString *base = home ? @(home) : NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"Library/Helix/JIT/pairingFile.plist"];
}

+ (BOOL)helixBuiltInJITReady {
    id enabled = [lcUserDefaults objectForKey:@"helix.builtinJIT.enabled"];
    if (enabled && ![enabled boolValue]) return NO;
    return [NSFileManager.defaultManager fileExistsAtPath:[self helixPairingPath]];
}

/// The script a game uses: its own (if it sent one), or the bundled script chosen on its card.
+ (NSData *)helixScriptForApp:(NSString *)app {
    NSString *choice = [lcUserDefaults stringForKey:[@"helix.jit.script." stringByAppendingString:app]] ?: @"universal";
    if ([choice isEqualToString:@"none"]) return nil;
    if ([choice isEqualToString:@"app"]) {
        NSString *own = [lcUserDefaults stringForKey:[@"helix.jit.appScript." stringByAppendingString:app]];
        if (own) return [[NSData alloc] initWithBase64EncodedString:own options:0];
    }
    NSString *name = [choice isEqualToString:@"legacy"] ? @"legacy.js" : @"universal.js";
    NSString *dir = [NSUserDefaults.lcMainBundle.privateFrameworksPath stringByAppendingPathComponent:@"LiveContainerSwiftUI.framework"];
    return [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
}

+ (NSDictionary *)helixPendingForApp:(NSString *)app script:(NSData *)script {
    if (!app.length || ![self helixBuiltInJITReady]) return nil;
    NSData *pairing = [NSData dataWithContentsOfFile:[self helixPairingPath]];
    if (!pairing) return nil;
    NSMutableDictionary *pending = [@{ @"date": NSDate.date, @"helixPairing": pairing } mutableCopy];
    NSData *chosen = script.length ? script : [self helixScriptForApp:app];
    if (chosen.length) pending[@"helixScript"] = chosen;
    id port = [lcUserDefaults objectForKey:@"helix.jit.port"];
    if (port) pending[@"helixPort"] = port;
    if ([lcUserDefaults boolForKey:@"helix.jit.wireguard"]) pending[@"helixWireGuard"] = @YES;
    return pending;
}

+ (BOOL)helixHandleJITRequestURL:(NSURL *)url {
    if (![url.scheme.lowercaseString isEqualToString:@"stikjit"] || ![self helixBuiltInJITReady]) return NO;
    if (getenv("LP_HOME_PATH")) return NO;   // a multitask window: leave it to StikDebug
    NSString *app = [lcUserDefaults stringForKey:@"helix.running.app"];
    if (!app.length) return NO;
    // This game is set to use StikDebug: let the request through.
    if ([[lcUserDefaults stringForKey:[@"helix.jit.method." stringByAppendingString:app]] isEqualToString:@"stikDebug"]) return NO;

    NSString *scriptBase64 = nil;
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:@"script-data"]) scriptBase64 = item.value;
    }
    NSData *script = scriptBase64 ? [[NSData alloc] initWithBase64EncodedString:scriptBase64 options:NSDataBase64DecodingIgnoreUnknownCharacters] : nil;
    if (script.length) {
        // Remember the game's own script; its launches use it from now on.
        [lcUserDefaults setObject:[script base64EncodedStringWithOptions:0] forKey:[@"helix.jit.appScript." stringByAppendingString:app]];
        [lcUserDefaults setObject:@"app" forKey:[@"helix.jit.script." stringByAppendingString:app]];
    } else {
        NSString *saved = [lcUserDefaults stringForKey:[@"helix.jit.appScript." stringByAppendingString:app]];
        if (saved) script = [[NSData alloc] initWithBase64EncodedString:saved options:0];
    }

    // The helper has finished (the game dropped JIT, or asked again later): re-attach to
    // this running game in place, no relaunch.
    if (!helixJITHelperIsRunning()) {
        NSLog(@"[Helix JIT] %@ asked for JIT; re-attaching in place.", app);
        return helixReattachJIT(script);
    }

    // The helper is still attached (the game ignored it): relaunch with the game's own script.
    // A game that asks on every launch mustn't relaunch in a loop.
    NSDate *last = [lcUserDefaults objectForKey:@"helix.jit.requestRelaunchAt"];
    if ([last isKindOfClass:NSDate.class] && -last.timeIntervalSinceNow < 90) {
        NSLog(@"[Helix JIT] %@ asked for JIT again right after a relaunch; not relaunching.", app);
        return YES;
    }
    NSDictionary *pending = [self helixPendingForApp:app script:script];
    if (!pending) return NO;
    [lcUserDefaults setObject:pending forKey:@"helix.jit.pending"];

    // Relaunch this game with built-in JIT (the helper attaches with the game's script).
    [lcUserDefaults setObject:app forKey:@"selected"];
    NSString *container = [lcUserDefaults stringForKey:@"helix.running.container"];
    if (container) [lcUserDefaults setObject:container forKey:@"selectedContainer"];
    [lcUserDefaults setObject:NSDate.date forKey:@"helix.selectedDate"];
    [lcUserDefaults setObject:NSDate.date forKey:@"helix.jit.requestRelaunchAt"];
    [lcUserDefaults synchronize];
    NSLog(@"[Helix JIT] %@ asked StikDebug for JIT; relaunching with built-in JIT and its own script.", app);
    NSURL *log = [[self appGroupPath] URLByAppendingPathComponent:@"Helix/JIT.log"];
    if (log) {
        NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: app.lastPathComponent;
        NSString *line = [NSString stringWithFormat:@"[%@] %@ asked for JIT with %@. Relaunching with built-in JIT.\n",
                          [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle],
                          name, script.length ? @"its own script" : @"no script"];
        [NSFileManager.defaultManager createDirectoryAtURL:log.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [[line dataUsingEncoding:NSUTF8StringEncoding] writeToURL:log atomically:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ [self launchToGuestAppWithClassicMode:0]; });
    return YES;
}

@end
