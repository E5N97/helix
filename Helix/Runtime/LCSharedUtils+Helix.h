//
//  LCSharedUtils+Helix.h
//  Helix
//
//  Helix's built-in JIT entry points, added to LiveContainer's LCSharedUtils as a category so
//  LCSharedUtils.h/.m stay as upstream.
//

#import "../../LiveContainer/LCSharedUtils.h"

@interface LCSharedUtils (Helix)
/// Built-in JIT: a running game asked StikDebug for JIT with its own script. Saves the
/// script for that game and relaunches it with Helix's built-in JIT. NO if not handled.
+ (BOOL)helixHandleJITRequestURL:(NSURL *)url;
/// True when Helix's built-in JIT is set up (so games can be told "StikDebug" is available).
+ (BOOL)helixBuiltInJITReady;
/// What the JIT helper needs (pairing, script, port) for a game; nil if JIT isn't set up.
+ (NSDictionary *)helixPendingForApp:(NSString *)app script:(NSData *)script;
@end
