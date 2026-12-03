//
//  HelixSceneHost.h
//  Helix
//
//  Helix Core: hosts a game's scene from the helper process (LiveProcess) inside a Helix window.
//  Helix's own file, adapted from LiveContainer's AppSceneViewController (by s s, 2025) with only
//  the logic Helix windows need: no native iPad windows, no picture in picture.
//
#import "../../LiveContainerSwiftUI/MultitaskSupport/UIKitPrivate+MultitaskSupport.h"
#import "FoundationPrivate.h"
@import UIKit;
@import Foundation;

@class HelixSceneHost;

API_AVAILABLE(ios(16.0))
@protocol HelixSceneHostDelegate <NSObject>
- (void)sceneHostAppDidExit:(HelixSceneHost *)host;
- (void)sceneHost:(HelixSceneHost *)host didInitializeWithError:(NSError *)error;
- (void)sceneHost:(HelixSceneHost *)host didUpdateFromSettings:(UIMutableApplicationSceneSettings *)settings transitionContext:(id)context lifecycleActionType:(uint32_t)actionType;
- (void)sceneHostWillActivateScene:(HelixSceneHost *)host;
@end

API_AVAILABLE(ios(16.0))
@interface HelixSceneHost : UIViewController<_UISceneSettingsDiffAction>
@property(nonatomic) NSString *bundleId;
@property(nonatomic) NSString *dataUUID;
@property(nonatomic) int pid;
@property(nonatomic, weak) id<HelixSceneHostDelegate> delegate;
@property(nonatomic, readonly) BOOL isAppRunning;
@property(nonatomic) UIView *contentView;
@property(nonatomic) _UIScenePresenter *presenter;
@property(nonatomic) _UISceneHostingController *hostingController API_AVAILABLE(ios(17.0));
- (instancetype)initWithBundleId:(NSString *)bundleId dataUUID:(NSString *)dataUUID delegate:(id<HelixSceneHostDelegate>)delegate;
/// Applies scene settings (frame, safe area, orientation…).
- (void)updateSettingsWithBlock:(void (^)(UIMutableApplicationSceneSettings *settings))block;
/// Keeps the app foreground while its window is minimised (so it keeps running).
- (void)keepForeground;
- (void)terminate;
- (void)appTerminationCleanUp;
- (void)openURLScheme:(NSString *)urlString;
- (BOOL)usesHostingControllerAPI;
@end
