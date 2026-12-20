@import UniformTypeIdentifiers;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import "../LiveContainer/FoundationPrivate.h"

BOOL fixFilePicker;
static BOOL helixHostIdAlways;      // Helix: correct the host id for every picker, not only folder pickers
static BOOL helixFolderPickerOpen;  // Helix: the picker being set up is folder-only
__attribute__((constructor))
static void NSFMGuestHooksInit() {
    if(!NSUserDefaults.lcGuestAppId) return;
    fixFilePicker = [NSUserDefaults.guestAppInfo[@"doSymlinkInbox"] boolValue];
    
    swizzle(UIDocumentPickerViewController.class, @selector(initForOpeningContentTypes:asCopy:), @selector(hook_initForOpeningContentTypes:asCopy:));
    swizzle(UIDocumentPickerViewController.class, @selector(initWithDocumentTypes:inMode:), @selector(hook_initWithDocumentTypes:inMode:));
    swizzle(UIDocumentBrowserViewController.class, @selector(initForOpeningContentTypes:), @selector(hook_initForOpeningContentTypes));
    swizzleClassMethod(UTType.class, @selector(typeWithIdentifier:), @selector(hook_typeWithIdentifier:));
    if (fixFilePicker) {
        swizzle(NSURL.class, @selector(startAccessingSecurityScopedResource), @selector(hook_startAccessingSecurityScopedResource));
        swizzle(UIDocumentPickerViewController.class, @selector(setAllowsMultipleSelection:), @selector(hook_setAllowsMultipleSelection:));
    }
    // Helix: the host-identifier fix is on for every picker. A game always runs under Helix's signature with its own
    // bundle ID, so without it iOS can't match the two: folders on external drives are refused and the Recents tab
    // never loads. ("Fix file picker" used to be needed for this.)
    helixHostIdAlways = YES;
    swizzle(DOCConfiguration.class, @selector(setHostIdentifier:), @selector(hook_setHostIdentifier:));

}

// Helix: YES when an app asks for folders only. Covers UTType objects (initForOpeningContentTypes, SwiftUI's
// fileImporter) and the identifier strings the older initWithDocumentTypes:inMode: passes, for both
// public.folder and public.directory.
static BOOL helixIsFolderOnly(NSArray *types) {
    if ([types count] != 1) return NO;
    id t = types[0];
    NSString *ident = [t isKindOfClass:UTType.class] ? [(UTType *)t identifier] : ([t isKindOfClass:NSString.class] ? t : nil);
    return [ident isEqualToString:UTTypeFolder.identifier] || [ident isEqualToString:UTTypeDirectory.identifier];
}

// Helix: the same request as UTType objects, which initForOpeningContentTypes needs.
static NSArray<UTType *> *helixAsTypes(NSArray *types) {
    id t = types[0];
    return [t isKindOfClass:UTType.class] ? types : @[[UTType typeWithIdentifier:t] ?: UTTypeFolder];
}

@implementation UIDocumentPickerViewController(LiveContainerHook)

- (instancetype)hook_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes asCopy:(BOOL)asCopy {
    
    // Helix: a folder-only request is left as it is. iOS only opens the picker in folder mode when the types are
    // exactly [UTTypeFolder], and a copy of a folder on an external drive lands in the temporary Inbox, which iOS
    // empties. (UTTypeFolder is a system type, so it never needs replacing.)
    BOOL folderOnly = helixIsFolderOnly(contentTypes);
    helixFolderPickerOpen = folderOnly;
    if (folderOnly) {
        return [self hook_initForOpeningContentTypes:helixAsTypes(contentTypes) asCopy:asCopy];
    }
    
    // prevent crash when selecting only folder
    BOOL shouldMultiselect = NO;
    if (fixFilePicker && [contentTypes count] == 1 && contentTypes[0] == UTTypeFolder) {
        shouldMultiselect = YES;
    }
    
    // if app is going to choose any unrecognized file type, then we replace it with @[UTTypeItem, UTTypeFolder];
    NSArray<UTType *> * contentTypesNew = @[UTTypeItem, UTTypeFolder];
    

    
    if(fixFilePicker) {
        UIDocumentPickerViewController* ans = [self hook_initForOpeningContentTypes:contentTypesNew asCopy:YES];
        if(shouldMultiselect) {
            [ans hook_setAllowsMultipleSelection:YES];
        }
        return ans;
    } else {
        return [self hook_initForOpeningContentTypes:contentTypesNew asCopy:asCopy];
    }
}

- (instancetype)hook_initWithDocumentTypes:(NSArray<UTType *> *)contentTypes inMode:(NSUInteger)mode {
    return [self initForOpeningContentTypes:contentTypes asCopy:(mode == 1 ? NO : YES)];
}

- (void)hook_setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    if([self allowsMultipleSelection]) {
        return;
    }
    [self hook_setAllowsMultipleSelection:YES];
}

@end


@implementation UIDocumentBrowserViewController(LiveContainerHook)

- (instancetype)hook_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes {
    helixFolderPickerOpen = helixIsFolderOnly(contentTypes);
    if (helixFolderPickerOpen) {   // Helix: keep folder mode
        return [self hook_initForOpeningContentTypes:helixAsTypes(contentTypes)];
    }
    NSArray<UTType *> * contentTypesNew = @[UTTypeItem, UTTypeFolder];
    return [self hook_initForOpeningContentTypes:contentTypesNew];
}

@end


@implementation NSURL(LiveContainerHook)

- (BOOL)hook_startAccessingSecurityScopedResource {
    [self hook_startAccessingSecurityScopedResource];
    return YES;
}

@end

@implementation UTType(LiveContainerHook)

+(instancetype)hook_typeWithIdentifier:(NSString*)identifier {
    UTType* ans = [UTType hook_typeWithIdentifier:identifier];
    // imported / exported TypeWithIdentifier calls ___UTGetDeclarationStatusFromInfoPlist which directly creates types without tags from Info.plist
    if(ans) {
        return ans;
    } else if((ans = [UTType exportedTypeWithIdentifier:identifier])) {
        return ans;
    } else {
        return [UTType importedTypeWithIdentifier:identifier];
    }
}

@end


@implementation DOCConfiguration(LiveContainerHook)

- (void)hook_setHostIdentifier:(NSString *)ignored {
    if (!helixHostIdAlways && !helixFolderPickerOpen) {   // Helix: the hook is always installed, but only acts when asked
        [self hook_setHostIdentifier:ignored];
        return;
    }
    CFErrorRef error = NULL;
    void* taskSelf = SecTaskCreateFromSelf(NULL);
    CFTypeRef value = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("application-identifier"), &error);
    CFRelease(taskSelf);
    if (value) {
        NSString *entStr = (__bridge NSString *)value;
        CFRelease(value);
        NSRange dotRange = [entStr rangeOfString:@"."];
        if (dotRange.location != NSNotFound) {
               NSString *result = [entStr substringFromIndex:dotRange.location + 1];
            [self hook_setHostIdentifier:result];
        } else {
            [self hook_setHostIdentifier:entStr];
        }
    } else if (error) {
        NSLog(@"Error fetching entitlement: %@", error);
        CFRelease(error);
        [self hook_setHostIdentifier:ignored];
    }
}

@end
