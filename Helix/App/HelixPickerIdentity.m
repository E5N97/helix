// Helix: the file picker's "Recents" tab in Helix's own pickers (Install IPA, updates, imports).
//
// The picker tells the system which app is asking through -[DOCConfiguration setHostIdentifier:], which iOS fills
// with the bundle ID. The system answers Recents for the app it was really signed as (the application-identifier
// entitlement, minus the team prefix). When a signing tool leaves the two different, Recents waits forever while
// Browse still works. This sends the signed ID instead, only when they differ, so a correctly signed Helix is
// left exactly as it was.
//
// Games get the same correction in TweakLoader/DocumentPicker.m; both work out the same value, so they agree if a
// game runs in this process.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <Security/Security.h>

typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

NSString *const HelixPickerIdentityKey = @"helix.pickerIdentity";

static NSString *helixSignedAppID(void) {
    static NSString *signedID;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SecTaskRef task = SecTaskCreateFromSelf(NULL);
        if (!task) return;
        CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL);
        CFRelease(task);
        if (!value) return;
        if (CFGetTypeID(value) == CFStringGetTypeID()) {
            NSString *full = (__bridge NSString *)value;
            NSRange dot = [full rangeOfString:@"."];
            signedID = [(dot.location == NSNotFound ? full : [full substringFromIndex:dot.location + 1]) copy];
        }
        CFRelease(value);
    });
    return signedID;
}

__attribute__((constructor))
static void HelixPickerIdentityInit(void) {
    // Only Helix's own app process: TweakLoader handles games, and the helper extension has its own copy.
    if (![[NSBundle mainBundle].bundlePath hasSuffix:@".app"]) return;

    NSString *signedID = helixSignedAppID();
    NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
    // For the setup report: whether the two matched, never the IDs themselves.
    NSString *state = !signedID ? @"unknown" : ([signedID isEqualToString:bundleID] ? @"match" : ([signedID hasSuffix:@"*"] ? @"wildcard" : @"differs"));
    [[NSUserDefaults standardUserDefaults] setObject:state forKey:HelixPickerIdentityKey];
    if (![state isEqualToString:@"differs"]) return;

    Class cls = NSClassFromString(@"DOCConfiguration");
    SEL sel = NSSelectorFromString(@"setHostIdentifier:");
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method) return;
    typedef void (*SetterFn)(id, SEL, NSString *);
    SetterFn original = (SetterFn)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(id config, NSString *hostID) {
        // Replace only the automatic value (Helix's bundle ID, or nothing); anything else passes through.
        NSString *current = [NSBundle mainBundle].bundleIdentifier;
        if (!hostID || [hostID isEqualToString:bundleID] || [hostID isEqualToString:current]) {
            original(config, sel, helixSignedAppID());
        } else {
            original(config, sel, hostID);
        }
    }));
}
