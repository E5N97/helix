//
//  HelixGameRuntime.h
//  Helix
//
//  The only way LCBootstrap.m (upstream LiveContainer) calls into Helix's in-game code.
//

#import <Foundation/Foundation.h>

/// Just before the game starts: records which game is running, starts the performance overlay if
/// it's on for this game, and starts built-in JIT if Helix asked for it. Returns an error to show
/// instead of starting the game, or nil.
NSString *HelixGameWillStart(NSString *selectedApp, NSString *selectedContainer, BOOL (*jitEnabled)(void));

/// The game's Helix launch options: environment variables, language and extra arguments.
/// May replace argc/argv.
void HelixApplyLaunchOptions(NSDictionary *guestAppInfo, int *argc, char ***argv, bool is32bit);

/// Forgets a launch request more than a minute old, so it can't open a game next time Helix opens.
void HelixDropStaleLaunchRequest(NSString * __strong *selectedApp, NSString * __strong *selectedContainer);

/// Records play time, battery, heat and how the session ended, for the Home Screen widget and stats.
void HelixStartUsageRecorder(NSString *appKey);
