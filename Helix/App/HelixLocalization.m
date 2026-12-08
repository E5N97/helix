//
//  HelixLocalization.m
//  Helix
//
//  Helix's own text is translated in Helix.xcstrings (in this framework), apart from LiveContainer's
//  Localizable.xcstrings, so updates from LiveContainer never clash with it. SwiftUI's Text("…") and
//  String(localized:) look in the app's Localizable table; when a key isn't there, this looks in Helix's table
//  too, so Helix's views need no table name.
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@interface HelixLocalization : NSObject
@end

static NSBundle *helixBundle;
static NSString *const HelixMissing = @"<helix-missing>";
static NSString *(*HelixOriginalLookup)(id, SEL, NSString *, NSString *, NSString *);

// Helix's table in the user's own language. Callers like String(localized:) pass the locale (zh_CN, pt_BR…),
// which Helix's bundle doesn't name its folders after (zh-Hans, pt-BR), so let NSBundle choose.
static NSString *HelixLookUp(NSString *key) {
    NSString *mine = HelixOriginalLookup(helixBundle, @selector(localizedStringForKey:value:table:), key, HelixMissing, @"Helix");
    return [mine isEqualToString:HelixMissing] ? nil : mine;
}

// Only lookups in the app's own Localizable table that it can't answer.
static BOOL HelixShouldLookUp(NSBundle *bundle, NSString *key, NSString *table) {
    return bundle == NSBundle.mainBundle && key.length && (!table.length || [table isEqualToString:@"Localizable"]);
}

static BOOL HelixWasFound(NSString *found, NSString *key, NSString *value) {
    return found.length && ![found isEqualToString:key] && ![found isEqualToString:value ?: @""];
}

@implementation HelixLocalization

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        helixBundle = [NSBundle bundleForClass:self];
        Class c = NSBundle.class;

        // localizedStringForKey:value:table: (Objective-C, older SwiftUI)
        {
            SEL sel = @selector(localizedStringForKey:value:table:);
            Method m = class_getInstanceMethod(c, sel);
            NSString *(*original)(id, SEL, NSString *, NSString *, NSString *) = (void *)method_getImplementation(m);
            HelixOriginalLookup = original;
            method_setImplementation(m, imp_implementationWithBlock(^NSString *(NSBundle *b, NSString *key, NSString *value, NSString *table) {
                NSString *found = original(b, sel, key, value, table);
                if (!HelixShouldLookUp(b, key, table) || HelixWasFound(found, key, value)) return found;
                return HelixLookUp(key) ?: found;
            }));
        }
        // The other string lookups (String(localized:) goes through the private ones). Each starts key, value, table;
        // the rest are passed along untouched (on arm64 unused register arguments are harmless).
        for (NSString *name in @[@"localizedStringForKey:value:table:localizations:",
                                 @"localizedStringForKey:value:table:localization:",
                                 @"_localizedStringForKey:value:table:localizations:",
                                 @"_localizedStringForKey:value:table:bundleLocalizations:localization:preventMarkdownParsing:"]) {
            SEL sel = NSSelectorFromString(name);
            Method m = class_getInstanceMethod(c, sel);
            if (!m) continue;
            typedef NSString *(*Lookup)(id, SEL, NSString *, NSString *, NSString *, void *, void *, void *);
            Lookup original = (Lookup)method_getImplementation(m);
            method_setImplementation(m, imp_implementationWithBlock(^NSString *(NSBundle *b, NSString *key, NSString *value, NSString *table, void *x, void *y, void *z) {
                NSString *found = original(b, sel, key, value, table, x, y, z);
                if (!HelixShouldLookUp(b, key, table) || HelixWasFound(found, key, value)) return found;
                return HelixLookUp(key) ?: found;
            }));
        }
        // localizedAttributedStringForKey:value:table: (AttributedString(localized:), markdown in Text)
        {
            SEL sel = NSSelectorFromString(@"localizedAttributedStringForKey:value:table:");
            Method m = class_getInstanceMethod(c, sel);
            if (m) {
                NSAttributedString *(*original)(id, SEL, NSString *, NSString *, NSString *) = (void *)method_getImplementation(m);
                method_setImplementation(m, imp_implementationWithBlock(^NSAttributedString *(NSBundle *b, NSString *key, NSString *value, NSString *table) {
                    NSAttributedString *found = original(b, sel, key, value, table);
                    if (!HelixShouldLookUp(b, key, table) || HelixWasFound(found.string, key, value)) return found;
                    NSString *mine = HelixLookUp(key);
                    return mine ? [[NSAttributedString alloc] initWithString:mine] : found;
                }));
            }
        }
    });
}

@end
