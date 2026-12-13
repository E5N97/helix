//
//  main.m: Play Together sample (stream mode).
//
//  A tiny local-multiplayer "game": up to 4 coloured squares, one per controller, moved with the left
//  stick. Pressing A plays a short tone. That's all a game needs for Play Together in stream mode:
//
//  - Info.plist declares HelixPlayTogether, mode "stream" (Level 0). Helix streams the Metal picture
//    and the AudioQueue sound to guests, and their controllers arrive as extra GCControllers.
//  - Controllers are seated by GCController.playerIndex, never by connect order (see Seat below).
//  - Level 1, optional: the host's Menu button pauses the stream (HelixPlayStreamStop/Start), looked
//    up with dlsym so the same build runs outside Helix.
//
//  Single file on purpose: see build.sh.
//

#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <GameController/GameController.h>
#import <AudioToolbox/AudioToolbox.h>
#include <dlfcn.h>
#include <math.h>
#include "../../Helix/Runtime/HelixPlayTogether.h"

// MARK: - Helix (Level 1, optional)

static int  (*helixAvailable)(void);
static int  (*helixControllerPlayer)(const void *);
static void (*helixStreamStop)(void);
static int  (*helixStreamStart)(const HelixPlayStreamOptions *);

static void LoadHelix(void) {
    helixAvailable        = dlsym(RTLD_DEFAULT, "HelixPlayAvailable");
    helixControllerPlayer = dlsym(RTLD_DEFAULT, "HelixPlayStreamControllerPlayer");
    helixStreamStop       = dlsym(RTLD_DEFAULT, "HelixPlayStreamStop");
    helixStreamStart      = dlsym(RTLD_DEFAULT, "HelixPlayStreamStart");
    NSLog(@"Play Sample: Helix Play Together API %d", helixAvailable ? helixAvailable() : 0);
}

// MARK: - Seat

/// Which seat (0-3) a controller plays in. Guests' controllers from Helix already carry their seat in
/// playerIndex (player 2 = GCControllerPlayerIndex2). A pad with no index is the host's own: seat 0.
/// Never seat by connect order: a guest who connects first would take the host's seat.
static NSInteger Seat(GCController *controller) {
    if (helixControllerPlayer) {
        int player = helixControllerPlayer((__bridge const void *)controller);
        if (player >= 1) return player;   // 1-3: a Play Together guest
    }
    NSInteger index = controller.playerIndex;
    return (index >= 0 && index < 4) ? index : 0;
}

// MARK: - Sound (AudioQueue, which Helix captures in stream mode)

static AudioQueueRef gQueue;
static AudioQueueBufferRef gBuffers[3];
static volatile double gToneHz;        // 0 = silence
static volatile int gToneFrames;       // frames left in the current tone
static double gPhase;

static void Fill(void *user, AudioQueueRef queue, AudioQueueBufferRef buffer) {
    float *out = buffer->mAudioData;
    const UInt32 frames = buffer->mAudioDataBytesCapacity / (2 * sizeof(float));
    for (UInt32 i = 0; i < frames; i++) {
        float s = 0;
        if (gToneFrames > 0) {
            s = 0.2f * sinf((float)gPhase);
            gPhase += 2 * M_PI * gToneHz / 48000.0;
            gToneFrames--;
        }
        out[i * 2] = out[i * 2 + 1] = s;
    }
    buffer->mAudioDataByteSize = frames * 2 * sizeof(float);
    AudioQueueEnqueueBuffer(queue, buffer, 0, NULL);
}

static void StartSound(void) {
    AudioStreamBasicDescription f = {
        .mSampleRate = 48000, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 8, .mFramesPerPacket = 1, .mBytesPerFrame = 8,
        .mChannelsPerFrame = 2, .mBitsPerChannel = 32,
    };
    if (AudioQueueNewOutput(&f, Fill, NULL, NULL, NULL, 0, &gQueue) != noErr) return;
    for (int i = 0; i < 3; i++) {
        AudioQueueAllocateBuffer(gQueue, 1024 * 8, &gBuffers[i]);
        Fill(NULL, gQueue, gBuffers[i]);
    }
    AudioQueueStart(gQueue, NULL);
}

static void Beep(NSInteger seat) {
    static const double notes[4] = {523.25, 659.25, 783.99, 1046.5};   // C E G C
    gToneHz = notes[seat & 3];
    gToneFrames = 48000 / 6;
}

// MARK: - Picture (Metal on a CAMetalLayer, which Helix captures in stream mode)

static NSString *const kShaders =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct Box { float4 rect; float4 color; };\n"
     "struct Out { float4 position [[position]]; float4 color; };\n"
     "vertex Out box_vertex(uint v [[vertex_id]], constant Box &box [[buffer(0)]]) {\n"
     "    float2 corner = float2(v & 1, v >> 1);\n"
     "    float2 p = box.rect.xy + corner * box.rect.zw;\n"
     "    Out o; o.position = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1); o.color = box.color; return o;\n"
     "}\n"
     "fragment float4 box_fragment(Out in [[stage_in]]) { return in.color; }\n";

typedef struct { float rect[4]; float color[4]; } Box;

@interface GameView : UIView
@end

@implementation GameView {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    CADisplayLink *_link;
    float _x[4], _y[4];
    BOOL _paused, _menuWasDown, _aWasDown[4];
}

+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _device = MTLCreateSystemDefaultDevice();
    _queue = [_device newCommandQueue];
    NSError *error;
    id<MTLLibrary> library = [_device newLibraryWithSource:kShaders options:nil error:&error];
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [library newFunctionWithName:@"box_vertex"];
    d.fragmentFunction = [library newFunctionWithName:@"box_fragment"];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!_pipeline) NSLog(@"Play Sample: %@", error);
    CAMetalLayer *layer = (CAMetalLayer *)self.layer;
    layer.device = _device;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    for (int i = 0; i < 4; i++) { _x[i] = 0.2f + 0.2f * i; _y[i] = 0.5f; }
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CAMetalLayer *layer = (CAMetalLayer *)self.layer;
    CGFloat scale = self.window.screen.scale ?: 2;
    layer.drawableSize = CGSizeMake(self.bounds.size.width * scale, self.bounds.size.height * scale);
}

- (void)readControllers {
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *pad = controller.extendedGamepad;
        if (!pad) continue;
        NSInteger seat = Seat(controller);
        _x[seat] = fminf(fmaxf(_x[seat] + pad.leftThumbstick.xAxis.value * 0.01f, 0), 0.92f);
        _y[seat] = fminf(fmaxf(_y[seat] - pad.leftThumbstick.yAxis.value * 0.01f, 0), 0.85f);
        BOOL a = pad.buttonA.isPressed;
        if (a && !_aWasDown[seat]) Beep(seat);
        _aWasDown[seat] = a;
        // Level 1: the host's Menu button pauses what guests see.
        if (seat == 0) {
            BOOL menu = pad.buttonMenu.isPressed;
            if (menu && !_menuWasDown && helixStreamStop && helixStreamStart) {
                _paused = !_paused;
                if (_paused) helixStreamStop(); else helixStreamStart(NULL);
            }
            _menuWasDown = menu;
        }
    }
}

- (void)tick {
    [self readControllers];
    id<CAMetalDrawable> drawable = [(CAMetalLayer *)self.layer nextDrawable];
    if (!drawable || !_pipeline) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = _paused ? MTLClearColorMake(0.2, 0.1, 0.1, 1) : MTLClearColorMake(0.08, 0.08, 0.12, 1);
    id<MTLCommandBuffer> commands = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:_pipeline];
    static const float colors[4][4] = {{0.95f, 0.8f, 0.3f, 1}, {0.3f, 0.7f, 1, 1}, {0.4f, 0.9f, 0.5f, 1}, {1, 0.45f, 0.6f, 1}};
    for (int i = 0; i < 4; i++) {
        Box box = {{_x[i], _y[i], 0.08f, 0.15f}, {colors[i][0], colors[i][1], colors[i][2], 1}};
        [encoder setVertexBytes:&box length:sizeof box atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [encoder endEncoding];
    [commands presentDrawable:drawable];
    [commands commit];
}

@end

// MARK: - App

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    UIViewController *root = [UIViewController new];
    root.view = [[GameView alloc] initWithFrame:windowScene.effectiveGeometry.coordinateSpace.bounds];
    self.window.rootViewController = root;
    [self.window makeKeyAndVisible];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    LoadHelix();
    StartSound();
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
