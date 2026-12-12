//
//  HelixGameBar.h
//  Helix
//
//  The Helix bar: an optional Liquid Glass bar in the corner of a game launched from Helix, with
//  the frame rate overlay, JIT, keep awake, sound, screenshot and back to Helix. On for every game
//  unless switched off on its card (While playing → Helix bar). Runs inside the game's process.
//

#import <UIKit/UIKit.h>

/// Whether the Helix bar is switched on for this game (its card in Helix).
BOOL HelixGameBarEnabledFor(NSString *app);

/// Shows the bar once the game is up, if it's switched on for this game.
void HelixStartGameBar(NSString *app);

/// A Play Together guest's stream view (in Helix): the bar on its window, with the picture choice, keep awake,
/// sound, Play Together and leave. `picture` cycles Fit, Fill and Stretch; `leave` ends the stream.
void HelixGameBarStartOnViewer(UIWindow *window, void (^picture)(void), void (^leave)(void));
void HelixGameBarStopOnViewer(void);

/// True once the bar is on screen (the frame rate overlay moves out of its corner).
BOOL HelixGameBarActive(void);

// Provided by HelixGameRuntime.m for the bar's buttons.
BOOL HelixPerfOverlayShown(void);
void HelixSetPerfOverlayShown(BOOL shown);
/// Moves the frame rate overlay (0 top left, 1 top right, 2 bottom left, 3 bottom right, 4 top middle,
/// 5 bottom middle), saves it as Helix's setting, and shows the overlay.
void HelixSetPerfOverlayPosition(NSInteger position);
BOOL HelixBuiltInJITActive(void);
void HelixReenableJITFromBar(void);
