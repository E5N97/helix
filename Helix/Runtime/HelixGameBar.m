//
//  HelixGameBar.m
//  Helix
//
//  The Helix bar, inside the game's process. A Liquid Glass bar in the bottom corner: the Helix logo
//  (tap to fold the bar away or bring it back), then frame rate overlay, re-enable JIT (built-in JIT
//  games only), keep screen awake, sound, screenshot, Play Together (when it's on), and back to Helix.
//
//  Same rules as HelixGameRuntime.m: it's added to the game's own window (no extra window, so
//  orientation and focus are untouched), taps are read as UIApplication delivers them and every
//  event is passed on unchanged, and nothing here asks GameController about controllers.
//

#import "HelixGameBar.h"
#import <dlfcn.h>
#import "HelixPlayTogetherCore.h"
#import "LCSharedUtils+Helix.h"
#import "../../LiveContainer/utils.h"

#include <dlfcn.h>
#include <notify.h>
#include <unistd.h>
#include <objc/runtime.h>
#include <objc/message.h>

// Defined in LCBootstrap.m.
extern NSUserDefaults *lcUserDefaults;
extern NSUserDefaults *lcSharedDefaults;
extern bool isLiveProcess;

/// In its own iPadOS window (not a Helix window): set as the game starts, from what Helix launched it as.
static BOOL helixBarInIPadWindow;
static void helixBarShowVersionMismatch(NSDictionary *info);

static id HelixBarPref(NSString *key) {
    return [lcUserDefaults objectForKey:key] ?: [lcSharedDefaults objectForKey:key];
}

/// On unless it's switched off on the game's card.
BOOL HelixGameBarEnabledFor(NSString *app) {
    if (!app.length) return NO;
    id on = HelixBarPref([@"helix.gameBar." stringByAppendingString:app]);
    return on ? [on boolValue] : YES;
}

static BOOL helixBarActive;
BOOL HelixGameBarActive(void) { return helixBarActive; }

// MARK: - Tap targets

@interface HelixBarTarget : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic, copy) void (^action)(void);
@property (nonatomic) BOOL draggable;   // hold, then drag to move the bar
@property (nonatomic, copy) void (^holdAction)(void);   // what holding the button does, if anything
@end
@implementation HelixBarTarget
@end

static NSMutableArray<HelixBarTarget *> *helixBarTargets;     // the bar's buttons
static NSMutableArray<HelixBarTarget *> *helixSheetTargets;   // the "back to Helix" sheet, while it's up

static HelixBarTarget *helixBarAddTarget(NSMutableArray *list, UIView *view, void (^action)(void)) {
    HelixBarTarget *t = [HelixBarTarget new];
    t.view = view;
    t.action = action;
    [list addObject:t];
    return t;
}

// MARK: - Views

// Like Backbone's bar, in the bottom corner on the right edge: a small glass pill with the logo and a fold
// button, then the buttons in a glass panel that runs off the edge (its right end is hidden past it), with a
// size button that stacks them in two rows. Folded, the logo pill alone is a tab on the edge. Hold the logo
// and drag to move the bar up or down. The message pill sits under the bar (over it near the bottom).
static const CGFloat helixBarOverhang = 40;     // how far the bar runs past the screen edge
static const CGFloat helixBarLift = 40;         // default gap between the bar and the bottom safe area
static UIStackView *helixBarRoot;
static UIVisualEffectView *helixBarPill;         // logo and fold
static UIVisualEffectView *helixBarPanel;        // size button and the buttons
static UIStackView *helixBarRows;                // one row, or two when tall
static NSLayoutConstraint *helixBarPillTrailing;
static NSLayoutConstraint *helixBarBottom;       // the bar's bottom, from the top of the window
static NSMutableDictionary<NSString *, UIView *> *helixBarButtons;
static NSArray<NSString *> *helixBarOrder;
static UIVisualEffectView *helixBarToast;
static UILabel *helixBarToastLabel;
static NSArray<NSLayoutConstraint *> *helixBarToastPlace;
static UIView *helixSheet;
static BOOL helixSheetIsPlay;                    // the Play Together sheet is up (it redraws as things change)
static BOOL helixBarExpanded;                    // starts folded
static __weak UIWindow *helixBarViewerWindow;     // a Play Together guest's stream view: the bar sits on it
static void (^helixBarViewerPicture)(void);      // its picture button (Fit, Fill, Stretch)
static void (^helixBarViewerLeave)(void);        // its home button (leave the stream)
static NSTimer *helixBarViewerTimer;
static BOOL helixBarTucked;                      // folded further: only a sliver of the tab shows at the edge
static HelixBarTarget *helixBarPillTarget;       // the tab itself, so the sliver can be tapped
static const CGFloat helixBarSliver = 14;        // how much of the tab shows when tucked
static BOOL helixBarTall;
static BOOL helixBarDragging;
static NSUInteger helixBarIdleToken;

static UIVisualEffectView *helixBarGlass(void) {
    UIVisualEffect *effect;
    // Clear glass, so the game shows through.
    if (@available(iOS 26.0, *)) effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
    else effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    glass.translatesAutoresizingMaskIntoConstraints = NO;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return glass;
}

/// Sheets hold text: darken the clear glass behind it so it reads over bright scenes.
static void helixBarDarken(UIVisualEffectView *card) {
    UIView *shade = [[UIView alloc] initWithFrame:card.contentView.bounds];
    shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    shade.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.62];
    shade.userInteractionEnabled = NO;
    [card.contentView insertSubview:shade atIndex:0];
}

/// Helix's logo, drawn here (a game can't load Helix's images): the double helix from the app icon,
/// orange to pink to purple, with cream rungs, on the icon's dark background.
static UIImage *helixBarLogo(CGFloat size) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef c = context.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

        CGContextSaveGState(c);
        CGContextAddEllipseInRect(c, CGRectMake(0, 0, size, size));
        CGContextClip(c);
        CGFloat bg[] = { 0.22, 0.155, 0.125, 1, 0.065, 0.052, 0.082, 1 };
        CGGradientRef back = CGGradientCreateWithColorComponents(space, bg, NULL, 2);
        CGContextDrawLinearGradient(c, back, CGPointMake(0, 0), CGPointMake(0, size), 0);
        CGGradientRelease(back);
        CGContextRestoreGState(c);

        CGFloat top = size * 0.2, bottom = size * 0.8, cx = size / 2, amp = size * 0.15;
        CGFloat (^xAt)(CGFloat, CGFloat) = ^CGFloat(CGFloat t, CGFloat side) { return cx + side * amp * cos(M_PI * 3 * t); };

        // Rungs between the strands, where they're apart.
        CGContextSetStrokeColorWithColor(c, [UIColor colorWithRed:1 green:0.95 blue:0.86 alpha:0.85].CGColor);
        CGContextSetLineWidth(c, MAX(0.75, size * 0.035));
        for (int i = 1; i < 14; i++) {
            CGFloat t = i / 14.0, y = top + (bottom - top) * t;
            CGFloat a = xAt(t, 1), b = xAt(t, -1);
            if (fabs(a - b) < size * 0.08) continue;
            CGContextMoveToPoint(c, MIN(a, b) + size * 0.04, y);
            CGContextAddLineToPoint(c, MAX(a, b) - size * 0.04, y);
        }
        CGContextStrokePath(c);

        // The two strands, filled with the gradient.
        CGMutablePathRef strands = CGPathCreateMutable();
        for (int s = 0; s < 2; s++) {
            CGFloat side = s ? -1 : 1;
            for (int i = 0; i <= 48; i++) {
                CGFloat t = i / 48.0, y = top + (bottom - top) * t;
                if (i == 0) CGPathMoveToPoint(strands, NULL, xAt(t, side), y);
                else CGPathAddLineToPoint(strands, NULL, xAt(t, side), y);
            }
        }
        CGContextSaveGState(c);
        CGContextAddPath(c, strands);
        CGContextSetLineWidth(c, size * 0.1);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextReplacePathWithStrokedPath(c);
        CGContextClip(c);
        CGFloat fg[] = { 1.0, 0.66, 0.30, 1, 1.0, 0.36, 0.54, 1, 0.61, 0.48, 1.0, 1 };
        CGFloat stops[] = { 0, 0.5, 1 };
        CGGradientRef strand = CGGradientCreateWithColorComponents(space, fg, stops, 3);
        CGContextDrawLinearGradient(c, strand, CGPointMake(0, top), CGPointMake(0, bottom), 0);
        CGGradientRelease(strand);
        CGContextRestoreGState(c);
        CGPathRelease(strands);
        CGColorSpaceRelease(space);
    }];
}

static UIView *helixBarButton(NSString *name, NSString *symbol) {
    UIView *button = [UIView new];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.layer.cornerRadius = 16;
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    glyph.tag = 1;
    glyph.tintColor = UIColor.whiteColor;
    glyph.contentMode = UIViewContentModeScaleAspectFit;
    glyph.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
    glyph.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:glyph];
    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:32],
        [button.heightAnchor constraintEqualToConstant:32],
        [glyph.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    helixBarButtons[name] = button;
    return button;
}

/// On: a white circle with a dark glyph, like a switched-on control. Off: clear glass.
static void helixBarStyleButton(NSString *name, BOOL on, NSString *symbol) {
    UIView *button = helixBarButtons[name];
    UIImageView *glyph = [button viewWithTag:1];
    if (symbol) glyph.image = [UIImage systemImageNamed:symbol];
    button.backgroundColor = on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.12];
    glyph.tintColor = on ? UIColor.blackColor : UIColor.whiteColor;
}

/// A button that does something once (screenshot, JIT): it lights up for a moment.
static void helixBarFlash(NSString *name) {
    helixBarStyleButton(name, YES, nil);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.25 animations:^{ helixBarStyleButton(name, NO, nil); }];
    });
}

// MARK: - Sound

static float helixBarVolumeBeforeMute = -1;
static UIView *helixBarVolumeView;

static float helixBarVolume(void) {
    dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio", RTLD_LAZY);
    id session = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"AVAudioSession"), NSSelectorFromString(@"sharedInstance"));
    return session ? [[session valueForKey:@"outputVolume"] floatValue] : 1;
}

static BOOL helixBarMuted(void) { return helixBarVolume() < 0.01; }

/// Sets the phone's volume through a hidden MPVolumeView, the way apps with their own volume control do.
static void helixBarSetVolume(float volume, UIWindow *window) {
    if (!helixBarVolumeView) {
        dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_LAZY);
        Class cls = NSClassFromString(@"MPVolumeView");
        if (!cls) return;
        helixBarVolumeView = [[cls alloc] initWithFrame:CGRectMake(-400, -400, 10, 10)];
        helixBarVolumeView.alpha = 0.01;
        helixBarVolumeView.userInteractionEnabled = NO;
    }
    if (helixBarVolumeView.window != window) [window addSubview:helixBarVolumeView];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        for (UIView *view in helixBarVolumeView.subviews) {
            if (![view isKindOfClass:UISlider.class]) continue;
            [(UISlider *)view setValue:volume animated:NO];
            [(UISlider *)view sendActionsForControlEvents:UIControlEventValueChanged];
        }
    });
}

// MARK: - Refresh, toast, folding

/// Puts the buttons in one row, or two rows when the bar is tall. JIT only shows for built-in JIT games.
static BOOL helixBarLaidOutJIT;
static void helixBarLayoutButtons(void) {
    helixBarLaidOutJIT = HelixBuiltInJITActive();
    for (UIView *row in helixBarRows.arrangedSubviews.copy) {
        [helixBarRows removeArrangedSubview:row];
        [row removeFromSuperview];
    }
    NSMutableArray<UIView *> *shown = [NSMutableArray array];
    NSArray *order = helixBarViewerWindow ? @[@"picture", @"awake", @"sound", @"play", @"home"] : helixBarOrder;
    for (NSString *name in order) {
        if ([name isEqualToString:@"jit"] && !helixBarLaidOutJIT) continue;
        if ([name isEqualToString:@"play"] && !HelixPlayTogether.enabled) continue;
        [shown addObject:helixBarButtons[name]];
    }
    if (shown.count == 0) return;   // every button switched off in Settings
    NSUInteger perRow = helixBarTall ? (shown.count + 1) / 2 : shown.count;
    for (NSUInteger i = 0; i < shown.count; i += perRow) {
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:[shown subarrayWithRange:NSMakeRange(i, MIN(perRow, shown.count - i))]];
        row.spacing = 6;
        row.alignment = UIStackViewAlignmentCenter;
        [helixBarRows addArrangedSubview:row];
    }
}

static void helixBarRefresh(void) {
    if (!helixBarRoot) return;
    if (helixBarLaidOutJIT != HelixBuiltInJITActive()) helixBarLayoutButtons();
    helixBarStyleButton(@"fps", HelixPerfOverlayShown(), nil);
    helixBarStyleButton(@"size", helixBarTall, nil);
    BOOL awake = UIApplication.sharedApplication.idleTimerDisabled;
    helixBarStyleButton(@"awake", awake, awake ? @"sun.max.fill" : @"sun.max");
    BOOL muted = helixBarMuted();
    helixBarStyleButton(@"sound", muted, muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill");
    HelixPlayState play = HelixPlayTogether.shared.state;
    helixBarStyleButton(@"play", play == HelixPlayStateHosting || play == HelixPlayStateJoined, nil);
}

static void helixBarToastShow(NSString *text) {
    UIWindow *host = helixBarRoot.window;
    if (!host) return;
    if (!helixBarToast) {
        helixBarToast = helixBarGlass();
        helixBarToast.userInteractionEnabled = NO;
        helixBarToast.layer.cornerRadius = 16;
        helixBarToastLabel = [UILabel new];
        helixBarToastLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        helixBarToastLabel.textColor = UIColor.whiteColor;
        helixBarToastLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [helixBarToast.contentView addSubview:helixBarToastLabel];
        [NSLayoutConstraint activateConstraints:@[
            [helixBarToastLabel.leadingAnchor constraintEqualToAnchor:helixBarToast.contentView.leadingAnchor constant:14],
            [helixBarToastLabel.trailingAnchor constraintEqualToAnchor:helixBarToast.contentView.trailingAnchor constant:-(helixBarOverhang + 16)],
            [helixBarToastLabel.centerYAnchor constraintEqualToAnchor:helixBarToast.contentView.centerYAnchor],
            [helixBarToast.heightAnchor constraintEqualToConstant:32],
        ]];
    }
    if (helixBarToast.window != host) {
        [helixBarToast removeFromSuperview];
        [host addSubview:helixBarToast];
        [helixBarToast.trailingAnchor constraintEqualToAnchor:host.trailingAnchor constant:helixBarOverhang].active = YES;
        helixBarToastPlace = nil;
    }
    // Under the bar, or over it when the bar is near the bottom of the screen.
    if (helixBarToastPlace) [NSLayoutConstraint deactivateConstraints:helixBarToastPlace];
    BOOL roomBelow = host.bounds.size.height - host.safeAreaInsets.bottom - CGRectGetMaxY(helixBarRoot.frame) > 44;
    helixBarToastPlace = @[roomBelow ? [helixBarToast.topAnchor constraintEqualToAnchor:helixBarRoot.bottomAnchor constant:8]
                                     : [helixBarToast.bottomAnchor constraintEqualToAnchor:helixBarRoot.topAnchor constant:-8]];
    [NSLayoutConstraint activateConstraints:helixBarToastPlace];
    [host layoutIfNeeded];
    [host bringSubviewToFront:helixBarToast];
    helixBarToastLabel.text = text;
    static NSUInteger token;
    NSUInteger mine = ++token;
    [helixBarToast.layer removeAllAnimations];
    [UIView animateWithDuration:0.2 animations:^{ helixBarToast.alpha = 1; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mine != token) return;
        [UIView animateWithDuration:0.3 animations:^{ helixBarToast.alpha = 0; }];
    });
}

/// Auto-hide (on unless switched off in Settings): the bar starts tucked away and tucks itself again after a
/// few seconds without a tap.
static BOOL helixBarAutoHide(void) {
    id on = HelixBarPref(@"helix.gameBar.autoHide");
    return !on || [on boolValue];
}

/// How far right the folded tab moves so only a sliver of it is left on screen.
static CGFloat helixBarTuckOffset(void) {
    [helixBarRoot.superview layoutIfNeeded];
    return MAX(0, helixBarPill.bounds.size.width - helixBarOverhang - helixBarSliver);
}

static void helixBarSetExpanded(BOOL expanded);

/// Tucked, the bar is folded and slid off the edge but for a sliver; a tap on it brings the tab back.
static void helixBarSetTucked(BOOL tucked, BOOL animated) {
    if (tucked && helixBarExpanded) helixBarSetExpanded(NO);
    helixBarTucked = tucked;
    void (^change)(void) = ^{
        helixBarRoot.transform = tucked ? CGAffineTransformMakeTranslation(helixBarTuckOffset(), 0) : CGAffineTransformIdentity;
        helixBarRoot.alpha = tucked ? 0.75 : 1;
    };
    if (animated) [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:change completion:nil];
    else change();
}

static void helixBarSetExpanded(BOOL expanded) {
    helixBarExpanded = expanded;
    if (expanded) helixBarRefresh();
    if (expanded && helixBarTucked) helixBarSetTucked(NO, YES);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:^{
        // Folded, the logo pill alone is a glass tab running off the edge, like Backbone's.
        helixBarPanel.hidden = !expanded;
        helixBarPanel.alpha = expanded ? 1 : 0;
        helixBarButtons[@"fold"].hidden = !expanded;
        helixBarButtons[@"fold"].alpha = expanded ? 1 : 0;
        helixBarPillTrailing.constant = -(expanded ? 8 : helixBarOverhang + 22);
        [helixBarRoot.superview layoutIfNeeded];
    } completion:nil];
}

static BOOL helixBarPressedNow(void);

static void helixBarSetTall(BOOL tall) {
    helixBarTall = tall;
    [lcUserDefaults setBool:tall forKey:@"helix.gameBar.tall"];
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:^{
        helixBarLayoutButtons();
        helixBarRefresh();
        [helixBarRoot.superview layoutIfNeeded];
    } completion:nil];
}

/// Tucks the bar away (or with auto-hide off, folds it) after a while without a tap, so it doesn't sit over the game.
static void helixBarTouched(void) {
    NSUInteger mine = ++helixBarIdleToken;
    if (helixBarAutoHide()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (mine == helixBarIdleToken && !helixBarTucked && !helixSheet && !helixBarDragging && !helixBarPressedNow())
                helixBarSetTucked(YES, YES);
        });
        return;
    }
    id autoFold = HelixBarPref(@"helix.gameBar.autoFold");
    if (autoFold && ![autoFold boolValue]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mine == helixBarIdleToken && helixBarExpanded && !helixSheet) helixBarSetExpanded(NO);
    });
}

// MARK: - Screenshot

@interface HelixBarSaver : NSObject
@end
@implementation HelixBarSaver
+ (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    dispatch_async(dispatch_get_main_queue(), ^{
        helixBarToastShow(error ? @"Couldn't save. Allow Photos for Helix in Settings." : @"Screenshot saved to Photos");
    });
}
@end

/// A plain 8-bit copy of `image` that doesn't depend on the display's memory.
static UIImage *helixBarFlatten(UIImage *image) {
    if (!image || image.size.width < 1 || image.size.height < 1) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    format.scale = image.scale;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [image drawAtPoint:CGPointZero]; }];
}

/// True when the picture is (almost) entirely black: checked on a 24×24 thumbnail.
static BOOL helixBarLooksBlack(UIImage *image) {
    CGImageRef cg = image.CGImage;
    if (!cg) return YES;
    enum { n = 24 };
    uint8_t px[n * n * 4];
    memset(px, 0, sizeof px);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, n, n, 8, n * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, n, n), cg);
    CGContextRelease(ctx);
    size_t bright = 0;
    for (size_t i = 0; i < (size_t)(n * n); i++) {
        if (px[i * 4] > 12 || px[i * 4 + 1] > 12 || px[i * 4 + 2] > 12) bright++;
    }
    return bright < 6;   // a few lit pixels out of 576 is still a black screen
}

static void helixBarScreenshot(void) {
    UIWindow *window = helixBarRoot.window;
    if (!window) return;
    helixBarRoot.hidden = YES;
    helixBarToast.hidden = YES;
    // Let the screen update without the bar, then draw it (this includes Metal and OpenGL games).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // What's on screen, as composited: drawing the view hierarchy made some games (SDL, Metal) lay their
        // views out again at the capture size, squashing the picture into a corner until they were resized.
        static CFTypeRef (*screenImage)(void);   // "Create": returns a retained UIImage
        static dispatch_once_t once;
        dispatch_once(&once, ^{ screenImage = (CFTypeRef (*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage"); });
        // The screen image is backed by the display's own memory and can be an extended-range format: copy it
        // into an ordinary 8-bit picture now, or Photos can end up with a black image. If the copy is still black
        // (iOS gave us a blank screen), draw the game's views instead, as Helix did before 3.0.
        UIImage *image = screenImage ? helixBarFlatten((__bridge_transfer UIImage *)screenImage()) : nil;
        if (!image || helixBarLooksBlack(image)) {
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
            format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:window.bounds format:format];
            UIImage *drawn = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:NO];
            }];
            if (drawn && (!image || !helixBarLooksBlack(drawn))) image = drawn;
        }
        helixBarRoot.hidden = NO;
        helixBarToast.hidden = NO;
        UIView *flash = [[UIView alloc] initWithFrame:window.bounds];
        flash.backgroundColor = UIColor.whiteColor;
        flash.userInteractionEnabled = NO;
        flash.alpha = 0.7;
        [window addSubview:flash];
        [UIView animateWithDuration:0.35 animations:^{ flash.alpha = 0; } completion:^(BOOL done) { [flash removeFromSuperview]; }];
        UIImageWriteToSavedPhotosAlbum(image, HelixBarSaver.class, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
    });
}

// MARK: - Back to Helix

static NSString *helixBarGameName(void) {
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
    return name.length ? name : @"The game";
}

static void helixBarCloseSheet(void) {
    UIView *sheet = helixSheet;
    helixSheet = nil;
    helixSheetIsPlay = NO;
    [sheet endEditing:YES];
    [helixSheetTargets removeAllObjects];
    [UIView animateWithDuration:0.2 animations:^{ sheet.alpha = 0; } completion:^(BOOL done) { [sheet removeFromSuperview]; }];
    helixBarTouched();
}

static void helixBarReturnToHelix(void) {
    // The same switch LiveContainer makes when a game opens its link back to the main app. Leave any Play Together
    // session first, so the other players are told straight away rather than when the connection times out.
    void (^go)(void) = ^{
        NSString *url = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=ui", NSUserDefaults.lcAppUrlScheme];
        [LCSharedUtils launchToGuestAppWithURL:[NSURL URLWithString:url]];
    };
    HelixPlayState state = HelixPlayTogether.enabled ? HelixPlayTogether.shared.state : HelixPlayStateOff;
    if (state == HelixPlayStateHosting || state == HelixPlayStateJoined || state == HelixPlayStateJoining) {
        [HelixPlayTogether.shared leave];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), go);
    } else go();
}

/// In a Helix window: asks Helix to minimise or close this game's window (HelixWindows listens for these).
static void helixBarTellWindow(const char *name) {
    int token;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, (uint64_t)getpid());
        notify_post(name);
        notify_cancel(token);
    }
}

static UIView *helixSheetButton(NSString *title, BOOL primary) {
    UIView *button = [UIView new];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.layer.cornerRadius = 22;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.backgroundColor = primary ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.14];
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    label.textColor = primary ? UIColor.blackColor : UIColor.whiteColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintEqualToConstant:44],
        [label.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    return button;
}

static void helixBarShowReturnSheet(void) {
    UIWindow *host = helixBarRoot.window;
    if (!host || helixSheet) return;
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];

    UIVisualEffectView *card = helixBarGlass();
    card.layer.cornerRadius = 28;
    helixBarDarken(card);
    // Full screen: the game has to close to go back to Helix. In a Helix window it can also just minimise.
    BOOL window = isLiveProcess;
    UILabel *title = [UILabel new];
    title.text = window ? [NSString stringWithFormat:@"Leave %@?", helixBarGameName()] : @"Return to Helix?";
    title.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *message = [UILabel new];
    message.text = window ? @"Minimise keeps it running in Helix's dock. Close quits it, and anything you haven't saved will be lost."
                          : [NSString stringWithFormat:@"%@ will close. Anything you haven't saved will be lost.", helixBarGameName()];
    message.font = [UIFont systemFontOfSize:14];
    message.textColor = [UIColor colorWithWhite:1 alpha:0.7];
    message.textAlignment = NSTextAlignmentCenter;
    message.numberOfLines = 0;
    UIView *leave = helixSheetButton(window ? @"Minimise" : @"Return to Helix", YES);
    UIView *quit = nil;
    // In its own iPadOS window, closing is left to iPadOS (the window's red button, or swiping it away), which
    // lets the game open again cleanly; closing it from inside didn't. Minimise still brings Helix forward.
    if (helixBarInIPadWindow) message.text = @"Minimise keeps it running and brings Helix forward. To quit it, close its window.";
    if (window && !helixBarInIPadWindow) {
        quit = helixSheetButton(@"Close", NO);
        for (UIView *v in quit.subviews) if ([v isKindOfClass:UILabel.class]) ((UILabel *)v).textColor = UIColor.systemRedColor;
    }
    UIView *stay = helixSheetButton(@"Keep Playing", NO);
    NSArray *items = quit ? @[title, message, leave, quit, stay] : @[title, message, leave, stay];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:items];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    [stack setCustomSpacing:18 afterView:message];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:stack];
    [dim addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:dim.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:dim.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300],
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:22],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-18],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-18],
    ]];

    // Front-most first when a tap lands: the buttons, then the card (does nothing), then the dimmed game (cancel).
    helixBarAddTarget(helixSheetTargets, dim, ^{ helixBarCloseSheet(); });
    helixBarAddTarget(helixSheetTargets, card, ^{});
    helixBarAddTarget(helixSheetTargets, stay, ^{ helixBarCloseSheet(); });
    if (window) {
        if (quit) helixBarAddTarget(helixSheetTargets, quit, ^{
            helixBarCloseSheet();
            // Leave any Play Together session first, so the others hear at once; then Helix stops the game and
            // closes its window (a Helix window or its own iPadOS one). Quit anyway if that hasn't happened in 3 s.
            BOOL inSession = HelixPlayTogether.enabled && HelixPlayTogether.shared.state != HelixPlayStateIdle;
            if (inSession) [HelixPlayTogether.shared stop];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((inSession ? 0.3 : 0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                helixBarTellWindow("com.E5N97.helix.window.close");
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                exit(0);
            });
        });
        helixBarAddTarget(helixSheetTargets, leave, ^{ helixBarCloseSheet(); helixBarTellWindow("com.E5N97.helix.window.home"); });
    } else {
        helixBarAddTarget(helixSheetTargets, leave, ^{ helixBarReturnToHelix(); });
    }

    helixSheet = dim;
    dim.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [host addSubview:dim];
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:^{
        dim.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

// MARK: - Frame rate overlay position

static NSString *const helixOverlayPositionNames[] = { @"top left", @"top right", @"bottom left", @"bottom right", @"top middle", @"bottom middle" };

/// Hold the frame rate button: pick where the overlay sits. Top row, then bottom row, left to right.
static void helixBarShowOverlayPositions(void) {
    UIWindow *host = helixBarRoot.window;
    if (!host || helixSheet) return;
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];

    UIVisualEffectView *card = helixBarGlass();
    card.layer.cornerRadius = 24;
    UILabel *title = [UILabel new];
    title.text = @"Frame rate overlay";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    title.textAlignment = NSTextAlignmentCenter;
    helixBarAddTarget(helixSheetTargets, dim, ^{ helixBarCloseSheet(); });
    helixBarAddTarget(helixSheetTargets, card, ^{});

    NSInteger current = [HelixBarPref(@"helix.perfOverlay.position") integerValue];
    NSArray<NSArray<NSNumber *> *> *grid = @[@[@0, @4, @1], @[@2, @5, @3]];
    NSArray *symbols = @[@"arrow.up.left", @"arrow.up.right", @"arrow.down.left", @"arrow.down.right", @"arrow.up", @"arrow.down"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray<NSNumber *> *line in grid) {
        NSMutableArray *cells = [NSMutableArray array];
        for (NSNumber *position in line) {
            BOOL on = HelixPerfOverlayShown() && position.integerValue == current;
            UIView *cell = [UIView new];
            cell.translatesAutoresizingMaskIntoConstraints = NO;
            cell.layer.cornerRadius = 12;
            cell.layer.cornerCurve = kCACornerCurveContinuous;
            cell.backgroundColor = on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.12];
            UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[position.integerValue]]];
            glyph.tintColor = on ? UIColor.blackColor : UIColor.whiteColor;
            glyph.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
            glyph.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:glyph];
            [NSLayoutConstraint activateConstraints:@[
                [cell.widthAnchor constraintEqualToConstant:64],
                [cell.heightAnchor constraintEqualToConstant:40],
                [glyph.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
                [glyph.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
            NSInteger value = position.integerValue;
            helixBarAddTarget(helixSheetTargets, cell, ^{
                HelixSetPerfOverlayPosition(value);
                helixBarCloseSheet();
                helixBarRefresh();
                helixBarToastShow([NSString stringWithFormat:@"Overlay: %@", helixOverlayPositionNames[value]]);
            });
            [cells addObject:cell];
        }
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:cells];
        row.spacing = 8;
        [rows addObject:row];
    }
    UIStackView *gridStack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    gridStack.axis = UILayoutConstraintAxisVertical;
    gridStack.spacing = 8;
    UILabel *hint = [UILabel new];
    hint.text = @"Tap the button to turn it on or off.";
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = [UIColor colorWithWhite:1 alpha:0.6];
    hint.textAlignment = NSTextAlignmentCenter;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, gridStack, hint]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:stack];
    [dim addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:dim.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:dim.centerYAnchor],
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-14],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-16],
    ]];

    helixSheet = dim;
    dim.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [host addSubview:dim];
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:^{
        dim.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

static void helixBarHome(void) {
    helixBarShowReturnSheet();
}


// MARK: - Play Together

static UILabel *helixSheetLabel(NSString *text, CGFloat size, UIFontWeight weight, CGFloat alpha) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = [UIColor colorWithWhite:1 alpha:alpha];
    label.numberOfLines = 0;
    return label;
}

/// A line in a list: a title, a smaller line under it, and a button on the right (nil for none).
static UIView *helixSheetRow(NSString *title, NSString *detail, NSString *button, UIView **buttonOut) {
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[helixSheetLabel(title, 15, UIFontWeightSemibold, 1)]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;
    if (detail.length) [text addArrangedSubview:helixSheetLabel(detail, 12, UIFontWeightRegular, 0.6)];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[text]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 10;
    if (button) {
        UIView *b = [UIView new];
        b.translatesAutoresizingMaskIntoConstraints = NO;
        b.layer.cornerRadius = 15;
        b.backgroundColor = UIColor.whiteColor;
        UILabel *label = helixSheetLabel(button, 14, UIFontWeightSemibold, 1);
        label.textColor = UIColor.blackColor;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [b addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [b.heightAnchor constraintEqualToConstant:30],
            [label.leadingAnchor constraintEqualToAnchor:b.leadingAnchor constant:14],
            [label.trailingAnchor constraintEqualToAnchor:b.trailingAnchor constant:-14],
            [label.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
        ]];
        [b setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [row addArrangedSubview:b];
        if (buttonOut) *buttonOut = b;
    }
    return row;
}

static UILabel *helixSheetHeading(NSString *text) {
    UILabel *label = helixSheetLabel(text.uppercaseString, 11, UIFontWeightBold, 0.5);
    return label;
}

/// Puts a glass card of `items` over the game (in a scroll view, for long lists in landscape).
static void helixBarPresentCard(NSArray<UIView *> *items, BOOL animated) {
    UIWindow *host = helixBarRoot.window;
    if (!host) return;
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
    UIVisualEffectView *card = helixBarGlass();
    card.layer.cornerRadius = 28;
    helixBarDarken(card);
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:items];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.alwaysBounceVertical = NO;
    [scroll addSubview:stack];
    [card.contentView addSubview:scroll];
    [dim addSubview:card];
    NSLayoutConstraint *fit = [scroll.heightAnchor constraintEqualToAnchor:stack.heightAnchor];
    fit.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:dim.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:dim.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:320],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:dim.heightAnchor constant:-40],
        [scroll.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:20],
        [scroll.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-16],
        [scroll.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:18],
        [scroll.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-18],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        fit,
    ]];
    // Behind everything in the list: the card does nothing, the dimmed game closes the sheet.
    [helixSheetTargets insertObject:[HelixBarTarget new] atIndex:0];
    ((HelixBarTarget *)helixSheetTargets[0]).view = card;
    ((HelixBarTarget *)helixSheetTargets[0]).action = ^{};
    [helixSheetTargets insertObject:[HelixBarTarget new] atIndex:0];
    ((HelixBarTarget *)helixSheetTargets[0]).view = dim;
    ((HelixBarTarget *)helixSheetTargets[0]).action = ^{ helixBarCloseSheet(); };
    helixSheet = dim;
    [host addSubview:dim];
    if (!animated) return;
    dim.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:0 animations:^{
        dim.alpha = 1;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

/// The text box for joining by name: Return joins too.
@interface HelixBarJoinField : NSObject <UITextFieldDelegate>
@end
@implementation HelixBarJoinField
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field.text.length) { [HelixPlayTogether.shared joinAddress:field.text]; helixBarCloseSheet(); }
    return NO;
}
@end
static HelixBarJoinField *helixBarJoinDelegate;
static NSString *helixBarJoinText;

static NSString *helixPeerLine(HelixPlayPeer *peer) {
    if (!peer.compatible) return [NSString stringWithFormat:@"On Helix %@ · you're on %@", peer.helixVersion, HelixPlayTogether.helixVersion];
    if (peer.hosting) return [NSString stringWithFormat:@"Hosting %@ · %ld of %ld", peer.game ?: @"a session", (long)peer.joined, (long)MAX(2, peer.players)];
    return peer.game ? [NSString stringWithFormat:@"Playing %@", peer.game] : @"In Helix";
}

static void helixBarShowPlaySheet(BOOL animated) {
    UIWindow *host = helixBarRoot.window;
    if (!host) return;
    if (helixSheet) {
        // Redrawing the Play Together sheet in place; any other sheet stays.
        if (!helixSheetIsPlay) return;
        UITextField *field = (UITextField *)[helixSheet viewWithTag:77];
        if (field.isFirstResponder) return;   // don't pull the keyboard away mid-typing
        helixBarJoinText = field.text;
        [helixSheet removeFromSuperview];
        helixSheet = nil;
        [helixSheetTargets removeAllObjects];
    }
    HelixPlayTogether *play = HelixPlayTogether.shared;
    NSDictionary *declared = HelixPlayTogetherDeclaration();
    BOOL supported = [declared isKindOfClass:NSDictionary.class];
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    NSMutableArray<HelixBarTarget *> *targets = [NSMutableArray array];
    void (^tap)(UIView *, void (^)(void)) = ^(UIView *view, void (^action)(void)) {
        HelixBarTarget *t = [HelixBarTarget new];
        t.view = view; t.action = action;
        [targets addObject:t];
    };

    UILabel *title = helixSheetLabel(@"Play Together", 18, UIFontWeightBold, 1);
    title.textAlignment = NSTextAlignmentCenter;
    [items addObject:title];

    HelixPlayState state = play.state;
    if (state == HelixPlayStateHosting || state == HelixPlayStateJoined) {
        [items addObject:helixSheetLabel(play.sessionName ?: @"Session", 14, UIFontWeightSemibold, 0.85)];
        [items addObject:helixSheetHeading(@"Players")];
        for (HelixPlayMember *m in play.members)
            [items addObject:helixSheetRow(m.isMe ? [m.name stringByAppendingString:@" (you)"] : m.name,
                                           m.player == 0 ? @"Host" : [NSString stringWithFormat:@"Player %ld", (long)m.player + 1], nil, NULL)];
        for (HelixPlayRequest *r in play.requests) {
            UIView *accept = nil;
            [items addObject:helixSheetRow(r.name, @"Wants to join", @"Accept", &accept)];
            NSString *rid = r.requestID;
            tap(accept, ^{ [HelixPlayTogether.shared acceptRequest:rid]; });
        }
        if (state == HelixPlayStateHosting) {
            NSString *where = play.tailscaleConnected
                ? [NSString stringWithFormat:@"Friends on Tailscale can join with %@%@.", play.tailscaleName ?: play.tailscaleAddress,
                   play.port && play.port != HelixPlayPort ? [NSString stringWithFormat:@":%u", play.port] : @""]
                : @"Players nearby see this in Helix under Nearby.";
            [items addObject:helixSheetLabel(where, 12, UIFontWeightRegular, 0.6)];
        }
        if (!supported) [items addObject:helixSheetLabel([NSString stringWithFormat:@"%@ hasn't added Play Together yet, so this session can only send a test ping.", helixBarGameName()], 12, UIFontWeightRegular, 0.6)];
        NSString *pings = play.controlPing || play.dataPing
            ? [NSString stringWithFormat:@"Control %@ · Data %@", play.controlPing ? [play.controlPing.stringValue stringByAppendingString:@" ms"] : @"–",
               play.dataPing ? [play.dataPing.stringValue stringByAppendingString:@" ms"] : @"–"]
            : @"Checks both channels";
        UIView *ping = nil;
        [items addObject:helixSheetRow(@"Test ping", pings, @"Send", &ping)];
        tap(ping, ^{ [HelixPlayTogether.shared sendPing]; });
        UIView *leave = helixSheetButton(state == HelixPlayStateHosting ? @"End Session" : @"Leave", NO);
        for (UIView *v in leave.subviews) if ([v isKindOfClass:UILabel.class]) ((UILabel *)v).textColor = UIColor.systemRedColor;
        [items addObject:leave];
        tap(leave, ^{ [HelixPlayTogether.shared leave]; });
    } else if (state == HelixPlayStateJoining) {
        [items addObject:helixSheetLabel(play.status ?: @"Asking to join…", 14, UIFontWeightRegular, 0.8)];
        UIView *cancel = helixSheetButton(@"Cancel", NO);
        [items addObject:cancel];
        tap(cancel, ^{ [HelixPlayTogether.shared leave]; });
    } else {
        NSString *game = helixBarGameName();
        UIView *hostButton = helixSheetButton(supported ? [NSString stringWithFormat:@"Host %@", game] : @"Host a Test Session", YES);
        [items addObject:hostButton];
        tap(hostButton, ^{
            NSString *mode = supported ? declared[@"mode"] : nil;
            NSInteger players = supported ? [declared[@"players"] integerValue] : 2;
            [HelixPlayTogether.shared hostGame:game bundle:NSBundle.mainBundle.bundleIdentifier mode:mode players:players ?: 2];
        });
        if (!supported) [items addObject:helixSheetLabel([NSString stringWithFormat:@"%@ hasn't added Play Together yet. A test session checks the connection with a ping.", game], 12, UIFontWeightRegular, 0.6)];

        NSArray *(^list)(NSString *, NSArray<HelixPlayPeer *> *) = ^NSArray *(NSString *heading, NSArray<HelixPlayPeer *> *peers) {
            NSMutableArray *rows = [NSMutableArray arrayWithObject:helixSheetHeading(heading)];
            for (HelixPlayPeer *peer in [peers subarrayWithRange:NSMakeRange(0, MIN(peers.count, 5))]) {
                UIView *join = nil;
                // A host on a different build still gets a Join button: it explains why they can't, rather than hiding it.
                BOOL canJoin = peer.hosting;
                [rows addObject:helixSheetRow(peer.name, helixPeerLine(peer), canJoin ? @"Join" : nil, canJoin ? &join : NULL)];
                if (join) tap(join, ^{
                    if (peer.compatible) [HelixPlayTogether.shared joinPeer:peer];
                    else {
                        helixBarShowVersionMismatch(@{@"name": peer.name, @"theirs": peer.helixVersion, @"mine": HelixPlayTogether.helixVersion, @"role": @"guest"});
                        // Still knock, so the host sees it too (only hosts that check builds; older ones would let it through).
                        if ([peer.helixVersion containsString:@"(build"]) [HelixPlayTogether.shared joinPeer:peer];
                    }
                });
            }
            if (peers.count == 0) [rows addObject:helixSheetLabel(@"No one yet. Others need Play Together on in Helix.", 12, UIFontWeightRegular, 0.5)];
            return rows;
        };
        [items addObjectsFromArray:list(@"Nearby", play.nearby)];
        if (play.tailscaleConnected) {
            [items addObjectsFromArray:list(@"Tailscale", play.tailscalePeers)];
            [items addObject:helixSheetLabel([NSString stringWithFormat:@"This device: %@", play.tailscaleName ?: play.tailscaleAddress], 12, UIFontWeightRegular, 0.5)];
        }

        [items addObject:helixSheetHeading(@"Join by name")];
        UITextField *field = [UITextField new];
        field.tag = 77;
        field.text = helixBarJoinText;
        field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Tailscale name or 100.x address"
                                                                      attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.4]}];
        field.textColor = UIColor.whiteColor;
        field.font = [UIFont systemFontOfSize:15];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeURL;
        field.returnKeyType = UIReturnKeyJoin;
        field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        field.layer.cornerRadius = 10;
        field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
        field.leftViewMode = UITextFieldViewModeAlways;
        [field.heightAnchor constraintEqualToConstant:38].active = YES;
        if (!helixBarJoinDelegate) helixBarJoinDelegate = [HelixBarJoinField new];
        field.delegate = helixBarJoinDelegate;
        [items addObject:field];
        tap(field, ^{ [field becomeFirstResponder]; });
        UIView *join = helixSheetButton(@"Join", NO);
        [items addObject:join];
        tap(join, ^{
            if (!field.text.length) { [field becomeFirstResponder]; return; }
            [HelixPlayTogether.shared joinAddress:field.text];
            helixBarJoinText = nil;
        });
    }
    if (play.status.length && state != HelixPlayStateJoining)
        [items addObject:helixSheetLabel(play.status, 12, UIFontWeightRegular, 0.55)];
    UIView *close = helixSheetButton(@"Close", NO);
    [items addObject:close];
    tap(close, ^{ helixBarCloseSheet(); });

    helixBarPresentCard(items, animated);
    [helixSheetTargets addObjectsFromArray:targets];
    helixSheetIsPlay = YES;
}

/// Host: a player left or dropped. Shown over whatever's up, like a join request, so it isn't missed.
static void helixBarShowPlayerLeft(NSDictionary *left) {
    if (!helixBarRoot.window) return;
    if (helixSheet) {
        if (!helixSheetIsPlay) return;   // something the player is answering: the toast says it instead
        [helixSheet removeFromSuperview];
        helixSheet = nil;
        helixSheetIsPlay = NO;
        [helixSheetTargets removeAllObjects];
    }
    NSString *name = left[@"name"] ?: @"A player";
    NSString *why = left[@"why"] ?: @"disconnected";
    UILabel *title = helixSheetLabel([NSString stringWithFormat:@"%@ %@", name, why], 18, UIFontWeightBold, 1);
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *detail = helixSheetLabel(@"They're no longer in your Play Together session. You're still hosting, so they can join again.", 13, UIFontWeightRegular, 0.7);
    detail.textAlignment = NSTextAlignmentCenter;
    UIView *ok = helixSheetButton(@"OK", YES);
    helixBarPresentCard(@[title, detail, ok], YES);
    helixBarAddTarget(helixSheetTargets, ok, ^{ helixBarCloseSheet(); });
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
}

/// Guest: the host ended the session or dropped. The game can't go on without it, so the only way on is back
/// to Helix. Replaces whatever's up, and tapping outside doesn't dismiss it.
static void helixBarShowHostGone(NSDictionary *gone) {
    if (!helixBarRoot.window) return;
    if (helixSheet) {
        [helixSheet removeFromSuperview];
        helixSheet = nil;
        helixSheetIsPlay = NO;
        [helixSheetTargets removeAllObjects];
    }
    UILabel *title = helixSheetLabel(gone[@"title"] ?: @"The host has disconnected", 18, UIFontWeightBold, 1);
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *detail = helixSheetLabel(@"The Play Together session is over. Go back to Helix to host or join another.", 13, UIFontWeightRegular, 0.7);
    detail.textAlignment = NSTextAlignmentCenter;
    UIView *back = helixSheetButton(@"Return to Helix", YES);
    helixBarPresentCard(@[title, detail, back], YES);
    ((HelixBarTarget *)helixSheetTargets[0]).action = ^{};   // tapping the game behind does nothing
    helixBarAddTarget(helixSheetTargets, back, ^{
        helixBarCloseSheet();
        if (!isLiveProcess) { helixBarReturnToHelix(); return; }
        // In a Helix window the game closes (there's nothing left to play); in its own iPadOS window, closing is
        // left to iPadOS, so Helix just comes forward.
        if (helixBarInIPadWindow) { helixBarTellWindow("com.E5N97.helix.window.home"); return; }
        helixBarTellWindow("com.E5N97.helix.window.close");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
    });
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
}

/// Host or guest: the two Helix builds differ, so joining can't work. Shown over whatever's up.
static void helixBarShowVersionMismatch(NSDictionary *info) {
    if (!helixBarRoot.window) return;
    if (helixSheet) {
        [helixSheet removeFromSuperview];
        helixSheet = nil;
        helixSheetIsPlay = NO;
        [helixSheetTargets removeAllObjects];
    }
    BOOL host = [info[@"role"] isEqualToString:@"host"];
    NSString *name = info[@"name"] ?: @"The other player";
    UILabel *title = helixSheetLabel(host ? [NSString stringWithFormat:@"%@ couldn't join", name] : @"Different Helix versions", 18, UIFontWeightBold, 1);
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *detail = helixSheetLabel(HelixPlayVersionMessage(name, info[@"theirs"], info[@"mine"] ?: HelixPlayTogether.helixVersion), 13, UIFontWeightRegular, 0.7);
    detail.textAlignment = NSTextAlignmentCenter;
    UIView *ok = helixSheetButton(@"OK", YES);
    helixBarPresentCard(@[title, detail, ok], YES);
    helixBarAddTarget(helixSheetTargets, ok, ^{ helixBarCloseSheet(); });
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
}

/// Host: someone wants to join. Shown over whatever's up.
static void helixBarShowRequest(HelixPlayRequest *request) {
    if (!helixBarRoot.window) return;
    if (helixSheet) {
        [helixSheet removeFromSuperview];
        helixSheet = nil;
        helixSheetIsPlay = NO;
        [helixSheetTargets removeAllObjects];
    }
    UILabel *title = helixSheetLabel([NSString stringWithFormat:@"%@ wants to join", request.name], 18, UIFontWeightBold, 1);
    title.textAlignment = NSTextAlignmentCenter;
    UILabel *detail = helixSheetLabel([NSString stringWithFormat:@"Helix %@ · Play Together", request.helixVersion], 13, UIFontWeightRegular, 0.6);
    detail.textAlignment = NSTextAlignmentCenter;
    UIView *accept = helixSheetButton(@"Accept", YES);
    UIView *decline = helixSheetButton(@"Decline", NO);
    helixBarPresentCard(@[title, detail, accept, decline], YES);
    NSString *rid = request.requestID;
    helixBarAddTarget(helixSheetTargets, accept, ^{ helixBarCloseSheet(); [HelixPlayTogether.shared acceptRequest:rid]; });
    helixBarAddTarget(helixSheetTargets, decline, ^{ helixBarCloseSheet(); [HelixPlayTogether.shared declineRequest:rid]; });
    // Tapping outside doesn't decline: it just waits.
    ((HelixBarTarget *)helixSheetTargets[0]).action = ^{};
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

static void helixBarWatchPlayTogether(void) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:HelixPlayTogetherRequest object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!helixBarExpanded) helixBarSetExpanded(YES);
        helixBarShowRequest(n.object);
    }];
    [center addObserverForName:HelixPlayTogetherPlayerLeft object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!helixBarExpanded) helixBarSetExpanded(YES);
        helixBarShowPlayerLeft(n.object);
    }];
    [center addObserverForName:HelixPlayTogetherHostGone object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!helixBarExpanded) helixBarSetExpanded(YES);
        helixBarShowHostGone(n.object);
    }];
    [center addObserverForName:HelixPlayTogetherVersionMismatch object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!helixBarExpanded) helixBarSetExpanded(YES);
        helixBarShowVersionMismatch(n.object);
    }];
    [center addObserverForName:HelixPlayTogetherMessage object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!helixSheetIsPlay) helixBarToastShow(n.object);
    }];
    [center addObserverForName:HelixPlayTogetherChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        helixBarRefresh();
        if (helixSheetIsPlay) helixBarShowPlaySheet(NO);
    }];
}

// MARK: - Building and placing the bar

static void helixBarBuild(void) {
    helixBarButtons = [NSMutableDictionary dictionary];
    helixBarTargets = [NSMutableArray array];
    helixSheetTargets = [NSMutableArray array];

    // The logo pill: the logo and the fold button.
    UIImageView *logo = [[UIImageView alloc] initWithImage:helixBarLogo(28)];
    logo.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *fold = helixBarButton(@"fold", @"rectangle.righthalf.inset.filled.arrow.right");
    UIStackView *pillRow = [[UIStackView alloc] initWithArrangedSubviews:@[logo, fold]];
    pillRow.spacing = 6;
    pillRow.alignment = UIStackViewAlignmentCenter;
    pillRow.translatesAutoresizingMaskIntoConstraints = NO;
    helixBarPill = helixBarGlass();
    helixBarPill.layer.cornerRadius = 24;
    [helixBarPill.contentView addSubview:pillRow];
    [NSLayoutConstraint activateConstraints:@[
        [logo.widthAnchor constraintEqualToConstant:28],
        [logo.heightAnchor constraintEqualToConstant:28],
        [helixBarPill.heightAnchor constraintEqualToConstant:48],
        [pillRow.leadingAnchor constraintEqualToAnchor:helixBarPill.contentView.leadingAnchor constant:10],
        (helixBarPillTrailing = [pillRow.trailingAnchor constraintEqualToAnchor:helixBarPill.contentView.trailingAnchor constant:-8]),
        [pillRow.centerYAnchor constraintEqualToAnchor:helixBarPill.contentView.centerYAnchor],
    ]];

    // The panel: the size button, then the buttons in one row (or two when tall).
    NSString *fpsSymbol = @"speedometer";
    if (@available(iOS 17.0, *)) fpsSymbol = @"gauge.with.dots.needle.67percent";
    UIView *size = helixBarButton(@"size", @"chevron.up.chevron.down");
    helixBarButton(@"fps", fpsSymbol);
    helixBarButton(@"jit", @"bolt.fill");
    helixBarButton(@"awake", @"sun.max");
    helixBarButton(@"sound", @"speaker.wave.2.fill");
    helixBarButton(@"shot", @"camera.fill");
    helixBarButton(@"home", @"house.fill");
    helixBarButton(@"play", @"person.2.fill");
    helixBarButton(@"picture", @"aspectratio");
    // Buttons switched off in Helix (Settings → In game → Customise Helix bar). The bit for each button is
    // its place in `all`; Play Together came later, so it has the last bit but sits before Home.
    NSInteger hidden = [HelixBarPref(@"helix.gameBar.hidden") integerValue];
    NSMutableArray *order = [NSMutableArray array];
    NSArray *all = @[@"fps", @"jit", @"awake", @"sound", @"shot", @"home", @"play"];
    for (NSNumber *i in @[@0, @1, @2, @3, @4, @6, @5]) if (!(hidden & (1 << i.integerValue))) [order addObject:all[i.integerValue]];
    helixBarOrder = order;
    UIView *divider = [UIView new];
    divider.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    helixBarRows = [UIStackView new];
    helixBarRows.axis = UILayoutConstraintAxisVertical;
    helixBarRows.spacing = 6;
    helixBarRows.alignment = UIStackViewAlignmentLeading;
    UIStackView *panelRow = [[UIStackView alloc] initWithArrangedSubviews:@[size, divider, helixBarRows]];
    panelRow.spacing = 8;
    panelRow.alignment = UIStackViewAlignmentCenter;
    panelRow.translatesAutoresizingMaskIntoConstraints = NO;
    helixBarPanel = helixBarGlass();
    helixBarPanel.layer.cornerRadius = 24;
    [helixBarPanel.contentView addSubview:panelRow];
    [NSLayoutConstraint activateConstraints:@[
        [divider.widthAnchor constraintEqualToConstant:1],
        [divider.heightAnchor constraintEqualToConstant:22],
        [panelRow.topAnchor constraintEqualToAnchor:helixBarPanel.contentView.topAnchor constant:8],
        [panelRow.bottomAnchor constraintEqualToAnchor:helixBarPanel.contentView.bottomAnchor constant:-8],
        [panelRow.leadingAnchor constraintEqualToAnchor:helixBarPanel.contentView.leadingAnchor constant:8],
        // The right end runs past the screen edge; keep the last button just inside it.
        [panelRow.trailingAnchor constraintEqualToAnchor:helixBarPanel.contentView.trailingAnchor constant:-(helixBarOverhang + 8)],
    ]];
    helixBarTall = [HelixBarPref(@"helix.gameBar.tall") boolValue];
    helixBarLayoutButtons();

    helixBarRoot = [[UIStackView alloc] initWithArrangedSubviews:@[helixBarPill, helixBarPanel]];
    helixBarRoot.spacing = 8;
    helixBarRoot.alignment = UIStackViewAlignmentCenter;
    helixBarRoot.translatesAutoresizingMaskIntoConstraints = NO;
    // Starts folded, unless it's set to start open.
    helixBarExpanded = [HelixBarPref(@"helix.gameBar.startOpen") boolValue];
    helixBarPanel.hidden = !helixBarExpanded;
    fold.hidden = !helixBarExpanded;
    helixBarPillTrailing.constant = -(helixBarExpanded ? 8 : helixBarOverhang + 22);

    // The whole tab, under the logo: when tucked, a tap anywhere on the sliver brings it back.
    helixBarPillTarget = helixBarAddTarget(helixBarTargets, helixBarPill, ^{ helixBarSetExpanded(!helixBarExpanded); });
    helixBarAddTarget(helixBarTargets, logo, ^{ helixBarSetExpanded(!helixBarExpanded); }).draggable = YES;
    helixBarAddTarget(helixBarTargets, fold, ^{ helixBarSetExpanded(!helixBarExpanded); });
    helixBarAddTarget(helixBarTargets, size, ^{ helixBarSetTall(!helixBarTall); });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"fps"], ^{
        BOOL on = !HelixPerfOverlayShown();
        HelixSetPerfOverlayShown(on);
        helixBarRefresh();
        helixBarToastShow(on ? @"Frame rate overlay on" : @"Frame rate overlay off");
    }).holdAction = ^{ helixBarShowOverlayPositions(); };
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"jit"], ^{
        helixBarFlash(@"jit");
        HelixReenableJITFromBar();
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"awake"], ^{
        BOOL on = !UIApplication.sharedApplication.idleTimerDisabled;
        UIApplication.sharedApplication.idleTimerDisabled = on;
        helixBarRefresh();
        helixBarToastShow(on ? @"Screen stays on" : @"Screen can sleep");
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"sound"], ^{
        UIWindow *window = helixBarRoot.window;
        if (helixBarMuted()) {
            helixBarSetVolume(helixBarVolumeBeforeMute > 0.01 ? helixBarVolumeBeforeMute : 0.5, window);
            helixBarToastShow(@"Sound on");
        } else {
            helixBarVolumeBeforeMute = helixBarVolume();
            helixBarSetVolume(0, window);
            helixBarToastShow(@"Sound off");
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ helixBarRefresh(); });
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"shot"], ^{
        helixBarFlash(@"shot");
        helixBarScreenshot();
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"home"], ^{
        helixBarFlash(@"home");
        if (helixBarViewerWindow) { if (helixBarViewerLeave) helixBarViewerLeave(); }
        else helixBarHome();
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"picture"], ^{
        helixBarFlash(@"picture");
        if (helixBarViewerPicture) helixBarViewerPicture();
    });
    helixBarAddTarget(helixBarTargets, helixBarButtons[@"play"], ^{ helixBarShowPlaySheet(YES); });
}

static UIWindow *helixBarForegroundWindow(void) {
    if (helixBarViewerWindow) return helixBarViewerWindow;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        UIWindow *w = ((UIWindowScene *)scene).keyWindow ?: ((UIWindowScene *)scene).windows.firstObject;
        if (w) return w;
    }
    return nil;
}

/// Keeps the bar's bottom on screen (between the safe areas).
static CGFloat helixBarClampY(UIWindow *host, CGFloat y) {
    CGFloat height = helixBarRoot.bounds.size.height > 0 ? helixBarRoot.bounds.size.height : 48;
    CGFloat lowest = host.bounds.size.height - host.safeAreaInsets.bottom - 4;
    CGFloat highest = host.safeAreaInsets.top + height + 4;
    return MAX(highest, MIN(lowest, y));
}

/// Where the player put the bar (as a share of the screen's height, so it survives rotation), or the
/// bottom corner.
static void helixBarPlace(UIWindow *host) {
    if (helixBarDragging || !helixBarBottom) return;
    CGFloat height = host.bounds.size.height;
    NSNumber *saved = HelixBarPref(@"helix.gameBar.bottom");
    CGFloat y = [saved isKindOfClass:NSNumber.class] ? saved.doubleValue * height : height - host.safeAreaInsets.bottom - helixBarLift;
    CGFloat clamped = helixBarClampY(host, y);
    if (fabs(helixBarBottom.constant - clamped) > 0.5) helixBarBottom.constant = clamped;
}

/// Puts the bar on the game's window (again, if the game swapped windows) and keeps it on top.
static void helixBarAttach(void) {
    UIWindow *host = helixBarForegroundWindow();
    if (!host) return;
    BOOL fresh = !helixBarRoot;
    if (fresh) {
        helixBarBuild();
        helixBarRefresh();
    }
    if (helixBarRoot.window != host) {
        [helixBarRoot removeFromSuperview];
        [host addSubview:helixBarRoot];
        helixBarBottom = [helixBarRoot.bottomAnchor constraintEqualToAnchor:host.topAnchor];
        [NSLayoutConstraint activateConstraints:@[
            [helixBarRoot.trailingAnchor constraintEqualToAnchor:host.trailingAnchor constant:helixBarOverhang],
            helixBarBottom,
        ]];
        [host layoutIfNeeded];
    }
    helixBarPlace(host);
    if (fresh) {
        // Starts tucked away with auto-hide, unless it's set to start open (then it tucks after the wait).
        if (helixBarAutoHide() && !helixBarExpanded) helixBarSetTucked(YES, NO);
        helixBarTouched();
    }
    [host bringSubviewToFront:helixBarRoot];   // games add their own views on top
    if (helixBarToast.window == host) [host bringSubviewToFront:helixBarToast];
    if (helixSheet.window == host) [host bringSubviewToFront:helixSheet];
    if (helixBarExpanded) helixBarRefresh();
}

// MARK: - Taps

static BOOL helixBarIsShowing(UIView *view) {
    if (!view.window) return NO;
    for (UIView *v = view; v; v = v.superview) if (v.hidden || v.alpha < 0.05) return NO;
    return YES;
}

static HelixBarTarget *helixBarTargetAt(UITouch *touch) {
    // Tucked, only the sliver is on screen: a slightly larger area around it brings the bar back.
    if (helixBarTucked && !helixSheet) {
        UIView *pill = helixBarPill;
        if (pill.window && touch.window == pill.window &&
            CGRectContainsPoint(CGRectInset(pill.bounds, -16, -8), [touch locationInView:pill])) return helixBarPillTarget;
        return nil;
    }
    NSArray *list = helixSheet ? helixSheetTargets : helixBarTargets;
    for (HelixBarTarget *t in list.reverseObjectEnumerator) {
        UIView *view = t.view;
        if (!view || !helixBarIsShowing(view) || touch.window != view.window) continue;
        if (CGRectContainsPoint(CGRectInset(view.bounds, -4, -4), [touch locationInView:view])) return t;
    }
    return nil;
}

// Taps are read as UIApplication delivers them, so they work in games whose own gesture handling would
// otherwise take the touch. The bar's views sit on top of the game, so a tap on the bar doesn't reach the game.
// Holding the logo for a moment picks the bar up; dragging then moves it up or down the edge.
static HelixBarTarget *helixBarPressed;
static __weak UITouch *helixBarPressedTouch;
static CGPoint helixBarPressPoint;
static CGFloat helixBarPressBottom;
static NSUInteger helixBarPressToken;
static BOOL helixBarHeld;
static BOOL helixBarPressedNow(void) { return helixBarPressed != nil; }

static void helixBarRelease(UIView *view) {
    [UIView animateWithDuration:0.2 animations:^{ view.transform = CGAffineTransformIdentity; }];
}

static void helixBarHandle(UIEvent *event) {
    for (UITouch *touch in event.allTouches) {
        if (touch.phase == UITouchPhaseBegan && !helixBarPressed) {
            HelixBarTarget *target = helixBarTargetAt(touch);
            if (!target) continue;
            helixBarPressed = target;
            helixBarPressedTouch = touch;
            helixBarPressPoint = [touch locationInView:touch.window];
            helixBarPressBottom = helixBarBottom.constant;
            UIView *view = target.view;
            [UIView animateWithDuration:0.12 animations:^{ view.transform = CGAffineTransformMakeScale(0.9, 0.9); }];
            if ((target.draggable || target.holdAction) && !helixBarTucked) {
                NSUInteger mine = ++helixBarPressToken;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (mine != helixBarPressToken || helixBarPressed != target || !helixBarPressedTouch) return;
                    if (target.holdAction) {
                        helixBarHeld = YES;
                        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
                        helixBarRelease(view);
                        target.holdAction();
                        return;
                    }
                    helixBarDragging = YES;
                    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
                    [UIView animateWithDuration:0.2 animations:^{ helixBarRoot.transform = CGAffineTransformMakeScale(1.05, 1.05); view.transform = CGAffineTransformIdentity; }];
                });
            }
        } else if (touch == helixBarPressedTouch && touch.phase == UITouchPhaseMoved) {
            CGPoint p = [touch locationInView:touch.window];
            if (helixBarDragging) {
                helixBarBottom.constant = helixBarClampY(touch.window, helixBarPressBottom + p.y - helixBarPressPoint.y);
                [touch.window layoutIfNeeded];
            } else if (hypot(p.x - helixBarPressPoint.x, p.y - helixBarPressPoint.y) > 12) {
                // Moved off before the hold: not a tap, not a drag.
                helixBarRelease(helixBarPressed.view);
                helixBarPressed = nil;
                helixBarPressedTouch = nil;
                helixBarPressToken++;
            }
        } else if (touch == helixBarPressedTouch && (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled)) {
            HelixBarTarget *target = helixBarPressed;
            helixBarPressed = nil;
            helixBarPressedTouch = nil;
            helixBarPressToken++;
            helixBarRelease(target.view);
            if (helixBarHeld) {   // the hold already did its thing
                helixBarHeld = NO;
                helixBarTouched();
                continue;
            }
            if (helixBarDragging) {
                helixBarDragging = NO;
                [UIView animateWithDuration:0.2 animations:^{ helixBarRoot.transform = CGAffineTransformIdentity; }];
                CGFloat height = touch.window.bounds.size.height;
                if (height > 0) [lcUserDefaults setDouble:helixBarBottom.constant / height forKey:@"helix.gameBar.bottom"];
                helixBarTouched();
                continue;
            }
            if (touch.phase == UITouchPhaseEnded && helixBarTargetAt(touch) == target) {
                void (^action)(void) = target.action;
                const BOOL wasTucked = helixBarTucked;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (wasTucked) helixBarSetTucked(NO, YES);   // the sliver brings the folded tab back
                    else action();
                    helixBarTouched();
                });
            }
        }
    }
}

static void helixBarWatchTouches(void) {
    Method m = class_getInstanceMethod(UIApplication.class, @selector(sendEvent:));
    IMP original = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(UIApplication *app, UIEvent *event) {
        if (event.type == UIEventTypeTouches && helixBarRoot.window) helixBarHandle(event);
        ((void (*)(id, SEL, UIEvent *))original)(app, @selector(sendEvent:), event);
    }));
}

// MARK: - Start

void HelixStartGameBar(NSString *app) {
    helixBarInIPadWindow = isLiveProcess && [[lcSharedDefaults objectForKey:@"helix.launch.iPadWindow"] boolValue];
    if (!HelixGameBarEnabledFor(app) && !HelixPlayTogetherLaunchedForSession()) return;
    helixBarActive = YES;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        static BOOL started;
        if (started) return;
        started = YES;
        helixBarWatchTouches();
        helixBarWatchPlayTogether();
        [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
            if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) helixBarAttach();
        }];
    }];
}

// MARK: - On a guest's stream

void HelixGameBarStartOnViewer(UIWindow *window, void (^picture)(void), void (^leave)(void)) {
    static BOOL watching;
    if (!watching) {
        watching = YES;
        helixBarWatchTouches();   // only acts on touches while the bar is on a window
    }
    HelixGameBarStopOnViewer();
    helixBarViewerWindow = window;
    helixBarViewerPicture = picture;
    helixBarViewerLeave = leave;
    helixBarAttach();
    // The stream view adds its own views: keep the bar on top, and placed after rotation.
    helixBarViewerTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
        if (helixBarViewerWindow) helixBarAttach();
    }];
}

void HelixGameBarStopOnViewer(void) {
    [helixBarViewerTimer invalidate];
    helixBarViewerTimer = nil;
    if (!helixBarViewerWindow && !helixBarRoot) return;
    if (helixSheet) helixBarCloseSheet();
    [helixBarRoot removeFromSuperview];
    [helixBarToast removeFromSuperview];
    helixBarToast = nil;
    helixBarRoot = nil;           // built again for the next stream (or game)
    helixBarBottom = nil;
    helixBarTucked = NO;
    helixBarExpanded = NO;
    helixBarViewerWindow = nil;
    helixBarViewerPicture = nil;
    helixBarViewerLeave = nil;
}
