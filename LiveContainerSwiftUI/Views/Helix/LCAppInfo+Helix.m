//
//  LCAppInfo+Helix.m
//  Helix
//

#import "LCAppInfo+Helix.h"
#import "../../../LiveContainer/LCMachOUtils.h"

@implementation LCAppInfo (Helix)

// The main executable and every framework and dylib it ships. LiveContainer only checked the executable.
- (BOOL)helixSignaturesValid {
    NSString *appPath = [self bundlePath];
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *exe = plist[@"CFBundleExecutable"];
    if (!exe || !checkCodeSignature([appPath stringByAppendingPathComponent:exe].UTF8String)) return NO;
    NSString *frameworks = [appPath stringByAppendingPathComponent:@"Frameworks"];
    for (NSString *item in [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:nil]) {
        NSString *path = [frameworks stringByAppendingPathComponent:item];
        NSString *binary = nil;
        if ([item hasSuffix:@".framework"]) {
            NSDictionary *fw = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
            binary = [path stringByAppendingPathComponent:fw[@"CFBundleExecutable"] ?: item.stringByDeletingPathExtension];
        } else if ([item hasSuffix:@".dylib"]) {
            binary = path;
        }
        if (binary && [NSFileManager.defaultManager fileExistsAtPath:binary] && !checkCodeSignature(binary.UTF8String)) return NO;
    }
    return YES;
}

- (id)helixOptionForKey:(NSString *)key {
    return _info[key];
}

- (void)setHelixOption:(id)value forKey:(NSString *)key {
    if (value) _info[key] = value; else [_info removeObjectForKey:key];
    [self save];
}

@end
