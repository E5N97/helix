//
//  HelixPlayStream.mm
//  Helix
//
//  Play Together "stream" mode: a game declares <HelixPlayTogether> mode = stream and gets online co-op with no
//  networking, video or sound code of its own. Lifted from Rayman Legends' ios_play.mm (the first game to stream),
//  with the game-specific parts replaced by hooks:
//
//   picture  host: every drawable the game presents (a hook on its command buffer's presentDrawable:) is scaled to
//            720p in that same command buffer, then HEVC (H.264 where HEVC has no low-latency mode), real time, no
//            B-frames, split into numbered packets of at most 1,200 bytes on the data channel. guest: reassembled and
//            shown with AVSampleBufferDisplayLayer; a missing packet drops frames up to the next full frame, which
//            the guest asks for. Each second the guest reports its losses and the host's bitrate follows.
//   sound    host: the game's final mix, taken from its RemoteIO render callback or its AudioQueue buffers, as
//            AAC-ELD. guest: an adaptive jitter buffer into AVAudioEngine, played up to 0.5% fast or slow.
//   pads     guest -> host, 120 a second, each packet the last 8 states. host: one virtual GCController per guest
//            (playerIndex = the guest's slot), announced with GCControllerDidConnectNotification.
//
//  The guest is Helix itself: it never opens the game, so it needs neither the game nor JIT.
//  Callbacks arrive on Helix's game queue (HelixPlayTogetherCore.m): everything here copies the bytes and returns.
//

extern "C" {
#import "HelixGameBar.h"
}
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include <dlfcn.h>
#include <os/lock.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <vector>

#import "HelixPlayTogether.h"
#import "HelixPlayTogetherCore.h"
extern "C" {
#include "../../litehook/src/litehook.h"
}

namespace {

#define slog(...) HelixPlayTogetherLog(@"stream: " __VA_ARGS__)

// MARK: Wire format (little-endian, inside Helix's channels)

constexpr uint32_t kProtocol = 3;  // 3: Helix's own stream (Rayman's 2, plus slot and pause)
enum : uint8_t {
    // control
    kHello = 1,       // host -> guest: u32 protocol, u8 players, then the host's Helix build
    kAudioCookie = 2, // host -> guest: AAC-ELD magic cookie
    kKeyRequest = 3,  // guest -> host: send a full frame
    kLossReport = 4,  // guest -> host: u32 shown, u32 lost (last second), u32 capture ms of the newest frame shown,
                      // u32 ms since it was shown (the host works out the whole picture delay from these)
    kSlot = 5,        // host -> guest: u8 the controller slot this guest drives (1-3)
    kPause = 6,       // host -> guest: u8 1 paused, 0 running
    // data
    kVideo = 0x10,    // u8 type, u8 codec, u8 flags (1: key), u8 0, u32 frame, u16 fragment, u16 count,
                      // u32 capture time (host ms); payload
    kAudio = 0x20,    // u8 type, u8 0 0 0, u32 sequence, u32 capture time (host ms); one AAC-ELD packet
    kPad = 0x30,      // u8 type, u8 count, u16 0, u32 newest sequence; count states (newest first), 12 bytes each
};
constexpr size_t kMaxData = 1200;
constexpr size_t kVideoHeader = 16;
constexpr size_t kAudioHeader = 12;
constexpr size_t kVideoChunk = kMaxData - kVideoHeader;
constexpr uint8_t kCodecHEVC = 0, kCodecH264 = 1;
constexpr int kPadHistory = 8;

// Pad state, 12 bytes: u16 buttons, u8 left trigger, u8 right trigger, i16 lx, ly, rx, ry.
enum : uint16_t {
    kUp = 0x0001, kDown = 0x0002, kLeft = 0x0004, kRight = 0x0008, kMenu = 0x0010, kOptions = 0x0020,
    kL3 = 0x0040, kR3 = 0x0080, kLB = 0x0100, kRB = 0x0200, kA = 0x1000, kB = 0x2000, kX = 0x4000, kY = 0x8000,
};

template <typename T> void put(std::vector<uint8_t> &v, T value) {
    const size_t at = v.size();
    v.resize(at + sizeof(T));
    std::memcpy(v.data() + at, &value, sizeof(T));
}
template <typename T> T get(const uint8_t *p) {
    T value;
    std::memcpy(&value, p, sizeof(T));
    return value;
}

double now_seconds() { return CACurrentMediaTime(); }
uint32_t ms_of(double seconds) { return uint32_t(int64_t(seconds * 1000.0)); }

std::string helix_build() {
    NSString *v = [NSBundle bundleForClass:NSClassFromString(@"HelixPlayTogether")].infoDictionary[@"CFBundleVersion"];
    if (!v) v = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"];
    return v ? v.UTF8String : "0";
}

// Counters for the log, every 5 seconds.
struct Stats {
    std::atomic<uint32_t> video_packets{0}, frames{0}, frames_lost{0}, key_requests{0}, keys{0};
    std::atomic<uint32_t> audio_packets{0}, audio_late{0}, audio_lost{0}, audio_dropped{0}, pads{0};
    std::atomic<uint32_t> buffer_ms{0}, audio_underruns{0}, audio_gap_frames{0}, audio_target_ms{0};
    std::atomic<int32_t> audio_ppm{0};
    std::atomic<int32_t> picture_delay_ms{-1};  // host: the whole picture delay, capture to the guest's screen
} g_stats;
dispatch_source_t g_stats_timer;

// MARK: Session state

std::atomic<int> g_role{0};            // HelixPlayRole, 0 when not in a session
std::atomic<int> g_player{-1};
std::atomic<int> g_guests{0};
std::atomic<int> g_players{2};         // what the game declared
std::atomic<bool> g_host_ready{false}; // this is a stream game's process, with the capture hooks in
std::atomic<bool> g_paused{false};     // Level 1: HelixPlayStreamStop
std::atomic<bool> g_manual_video{false}, g_manual_audio{false};  // Level 1: the game submits its own
std::atomic<int> g_drop_policy{0};
std::atomic<bool> g_viewer_up{false};

void viewer_open();
void viewer_close();
void viewer_status(NSString *text);

// MARK: - Host: picture

struct Video {
    dispatch_queue_t queue;  // the encoder's settings and the session (re)creation
    VTCompressionSessionRef session = nullptr;
    uint8_t codec = kCodecHEVC;
    int width = 0, height = 0;
    CVPixelBufferPoolRef pool = nullptr;
    CVMetalTextureCacheRef texture_cache = nullptr;
    id<MTLRenderPipelineState> pipeline;
    id<MTLSamplerState> sampler;
    std::atomic<bool> force_key{true};
    std::atomic<int> bitrate{6'000'000};
    std::atomic<int> in_flight{0};
    std::atomic<bool> busy{false};
    uint32_t frame = 0;  // the encoder's callback thread only
    double last_capture = 0;
    // Black bars the game draws itself (a 4:3 game on a wide screen) are cut off before encoding: a small copy
    // of the whole picture is measured once a second, and the crop (x, y, w, h of the source, 0-1) follows it.
    std::mutex crop_mutex;
    float crop[4] = {0, 0, 1, 1};
    float crop_seen[4] = {0, 0, 1, 1};  // the last measurement, applied when the next one agrees
    double next_measure = 0;
    std::atomic<bool> measuring{false};
    int clean_seconds = 0;
    bool adapted = false;
    bool failed = false;
} g_video;

constexpr const char *kScaleShader = R"(
#include <metal_stdlib>
using namespace metal;
struct V { float4 position [[position]]; float2 uv; };
vertex V hps_vs(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    V v;
    v.position = float4(uv * float2(2, -2) + float2(-1, 1), 0, 1);
    v.uv = uv;
    return v;
}
fragment float4 hps_fs(V in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]],
                       constant float4 &crop [[buffer(0)]]) {
    return float4(saturate(t.sample(s, crop.xy + in.uv * crop.zw).rgb), 1);
}
)";

void send_video_frame(CMSampleBufferRef sample) {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    if (!block) return;
    bool key = true;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (attachments && CFArrayGetCount(attachments)) {
        CFDictionaryRef a = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        key = !CFDictionaryContainsKey(a, kCMSampleAttachmentKey_NotSync);
    }
    std::vector<uint8_t> payload;
    if (key) {
        // The parameter sets first: the guest builds its decoder's format from them.
        CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
        size_t count = 0;
        const bool hevc = g_video.codec == kCodecHEVC;
        OSStatus status = hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, 0, nullptr, nullptr, &count, nullptr)
                               : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, 0, nullptr, nullptr, &count, nullptr);
        if (status != noErr) return;
        put<uint8_t>(payload, uint8_t(count));
        for (size_t i = 0; i < count; ++i) {
            const uint8_t *set = nullptr;
            size_t size = 0;
            status = hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, i, &set, &size, nullptr, nullptr)
                          : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, i, &set, &size, nullptr, nullptr);
            if (status != noErr) return;
            put<uint16_t>(payload, uint16_t(size));
            payload.insert(payload.end(), set, set + size);
        }
    }
    const size_t length = CMBlockBufferGetDataLength(block);
    const size_t at = payload.size();
    payload.resize(at + length);
    if (CMBlockBufferCopyDataBytes(block, 0, length, payload.data() + at) != kCMBlockBufferNoErr) return;

    const uint32_t captured = ms_of(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)));
    const uint32_t frame = ++g_video.frame;
    g_stats.frames.fetch_add(1, std::memory_order_relaxed);
    if (key) g_stats.keys.fetch_add(1, std::memory_order_relaxed);
    const size_t count = (payload.size() + kVideoChunk - 1) / kVideoChunk;
    if (count > 0xFFFF) return;
    uint8_t packet[kMaxData];
    for (size_t i = 0; i < count; ++i) {
        const size_t offset = i * kVideoChunk;
        const size_t n = std::min(kVideoChunk, payload.size() - offset);
        packet[0] = kVideo;
        packet[1] = g_video.codec;
        packet[2] = key ? 1 : 0;
        packet[3] = 0;
        std::memcpy(packet + 4, &frame, 4);
        const uint16_t fragment = uint16_t(i), total = uint16_t(count);
        std::memcpy(packet + 8, &fragment, 2);
        std::memcpy(packet + 10, &total, 2);
        std::memcpy(packet + 12, &captured, 4);
        std::memcpy(packet + kVideoHeader, payload.data() + offset, n);
        HelixPlaySendData(HELIX_PLAY_EVERYONE, packet, kVideoHeader + n);
    }
}

void encoded(void *, void *, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    g_video.in_flight.fetch_sub(1);
    if (status != noErr || !sample || (flags & kVTEncodeInfo_FrameDropped) || !CMSampleBufferDataIsReady(sample)) return;
    send_video_frame(sample);
}

void set_property(VTCompressionSessionRef s, CFStringRef key, CFTypeRef value) {
    const OSStatus status = VTSessionSetProperty(s, key, value);
    if (status != noErr) slog(@"encoder setting %@ not taken (%d)", (__bridge NSString *)key, int(status));
}

void apply_bitrate(VTCompressionSessionRef s, int bitrate) {
    set_property(s, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFTypeRef) @(bitrate));
    // At most 1.5x the average in any half second: a full frame is spread rather than one burst.
    VTSessionSetProperty(s, kVTCompressionPropertyKey_DataRateLimits, (__bridge CFTypeRef) @[ @(bitrate * 3 / 4 / 8), @0.5 ]);
}

// The encoder queue: a new session for a new size.
bool make_session(int width, int height) {
    if (g_video.session) {
        VTCompressionSessionCompleteFrames(g_video.session, kCMTimeInvalid);
        VTCompressionSessionInvalidate(g_video.session);
        CFRelease(g_video.session);
        g_video.session = nullptr;
    }
    if (g_video.pool) {
        CVPixelBufferPoolRelease(g_video.pool);
        g_video.pool = nullptr;
    }
    NSDictionary *low_latency = @{(__bridge NSString *)kVTVideoEncoderSpecification_EnableLowLatencyRateControl : @YES};
    struct Try { CMVideoCodecType type; uint8_t codec; NSDictionary *spec; };
    const Try tries[] = {{kCMVideoCodecType_HEVC, kCodecHEVC, low_latency},
                         {kCMVideoCodecType_H264, kCodecH264, low_latency},
                         {kCMVideoCodecType_HEVC, kCodecHEVC, nil}};
    VTCompressionSessionRef session = nullptr;
    for (const Try &t : tries) {
        if (VTCompressionSessionCreate(nullptr, width, height, t.type, (__bridge CFDictionaryRef)t.spec, nullptr, nullptr,
                                       encoded, nullptr, &session) == noErr) {
            g_video.codec = t.codec;
            slog(@"%s %dx%d%s", t.codec == kCodecHEVC ? "HEVC" : "H.264", width, height, t.spec ? ", low-latency rate control" : "");
            break;
        }
        session = nullptr;
    }
    if (!session) return false;
    set_property(session, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    set_property(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);  // no B-frames
    set_property(session, kVTCompressionPropertyKey_ProfileLevel,
                 g_video.codec == kCodecHEVC ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_ConstrainedHigh_AutoLevel);
    set_property(session, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFTypeRef) @60);
    set_property(session, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, (__bridge CFTypeRef) @10);
    set_property(session, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue);
    set_property(session, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2);
    set_property(session, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2);
    set_property(session, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2);
    apply_bitrate(session, g_video.bitrate.load());
    VTCompressionSessionPrepareToEncodeFrames(session);

    NSDictionary *attributes = @{
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (__bridge NSString *)kCVPixelBufferWidthKey : @(width),
        (__bridge NSString *)kCVPixelBufferHeightKey : @(height),
        (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
    };
    CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)attributes, &g_video.pool);
    g_video.session = session;
    g_video.width = width;
    g_video.height = height;
    g_video.force_key = true;
    return g_video.pool != nullptr;
}

// Draws the source (the part in crop) into a pixel buffer, in the present's command buffer.
CVMetalTextureRef draw_into(id<MTLCommandBuffer> command_buffer, id<MTLTexture> source, CVPixelBufferRef pixels,
                            const float crop[4]) {
    CVMetalTextureRef cv_texture = nullptr;
    if (CVMetalTextureCacheCreateTextureFromImage(nullptr, g_video.texture_cache, pixels, nullptr, MTLPixelFormatBGRA8Unorm,
                                                  CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0,
                                                  &cv_texture) != kCVReturnSuccess)
        return nullptr;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = CVMetalTextureGetTexture(cv_texture);
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder = [command_buffer renderCommandEncoderWithDescriptor:pass];
    if (!encoder) {
        CFRelease(cv_texture);
        return nullptr;
    }
    [encoder setRenderPipelineState:g_video.pipeline];
    [encoder setFragmentTexture:source atIndex:0];
    [encoder setFragmentSamplerState:g_video.sampler atIndex:0];
    [encoder setFragmentBytes:crop length:sizeof(float) * 4 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    return cv_texture;
}

// The video queue: finds the black bars in the small whole-picture copy. Only edges black all the way along
// (every pixel's brightest channel under 12 of 255) count, and only as much as both sides share, so dark
// scenery at one edge is never cut. A black screen (a fade) changes nothing. A new crop is used once two
// measurements a second apart agree.
void measure_bars(CVPixelBufferRef pixels) {
    if (CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    const int w = int(CVPixelBufferGetWidth(pixels)), h = int(CVPixelBufferGetHeight(pixels));
    const size_t stride = CVPixelBufferGetBytesPerRow(pixels);
    const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pixels);
    auto dark = [&](int x, int y) {
        const uint8_t *px = base + size_t(y) * stride + size_t(x) * 4;
        return std::max({px[0], px[1], px[2]}) < 12;
    };
    auto column_dark = [&](int x) { for (int y = 0; y < h; ++y) if (!dark(x, y)) return false; return true; };
    auto row_dark = [&](int y) { for (int x = 0; x < w; ++x) if (!dark(x, y)) return false; return true; };
    int left = 0, right = 0, top = 0, bottom = 0;
    while (left < w / 2 && column_dark(left)) ++left;
    while (right < w / 2 && column_dark(w - 1 - right)) ++right;
    while (top < h / 2 && row_dark(top)) ++top;
    while (bottom < h / 2 && row_dark(h - 1 - bottom)) ++bottom;
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    if (left >= w / 2 || top >= h / 2) return;  // all black: a fade or a loading screen
    // Both sides by the same amount, one pixel in past the edge (the scaled edge pixel is part bar), at most 40%.
    int side = std::min(left, right), cap = std::min(top, bottom);
    if (side) ++side;
    if (cap) ++cap;
    side = std::min(side, w * 2 / 5);
    cap = std::min(cap, h * 2 / 5);
    const float found[4] = {float(side) / w, float(cap) / h, 1 - 2.0f * side / w, 1 - 2.0f * cap / h};
    std::lock_guard<std::mutex> lock(g_video.crop_mutex);
    auto near = [](const float *a, const float *b) {
        for (int i = 0; i < 4; ++i) if (std::fabs(a[i] - b[i]) > 0.008f) return false;
        return true;
    };
    const bool steady = near(found, g_video.crop_seen);
    std::memcpy(g_video.crop_seen, found, sizeof found);
    if (!steady || near(found, g_video.crop)) return;
    std::memcpy(g_video.crop, found, sizeof found);
    slog(@"picture: %s, sending %.0f%% x %.0f%% of the screen", side || cap ? "black bars cut off" : "no black bars",
         found[2] * 100, found[3] * 100);
}

// The presenting thread, each frame: the game's picture into a 720p pixel buffer, in the present's own command
// buffer; to the encoder once the GPU is done with it.
void picture_tap(id<MTLCommandBuffer> command_buffer, id<MTLTexture> source) {
    if (g_guests.load(std::memory_order_relaxed) == 0 || g_paused.load() || g_video.busy.load() || g_video.failed) return;
    if (!command_buffer || !source || source.textureType != MTLTextureType2D) return;
    const double now = now_seconds();
    if (now - g_video.last_capture < 1.0 / 64) return;  // 60 a second, whatever the display's rate
    if (g_video.in_flight.load() >= 3) return;          // the encoder behind: skip a frame rather than queue latency
    if (source.framebufferOnly) return;                 // can't be read (the hook below should have prevented this)
    float crop[4];
    {
        std::lock_guard<std::mutex> lock(g_video.crop_mutex);
        std::memcpy(crop, g_video.crop, sizeof crop);
    }
    const double content_w = source.width * crop[2], content_h = source.height * crop[3];
    const int height = std::min<int>(720, int(content_h)) & ~1;
    int width = int(content_w * height / content_h + 8) & ~15;
    width = std::min(width, 1920);
    if (width < 64 || height < 64) return;
    if (!g_video.pipeline) {
        id<MTLDevice> device = command_buffer.device;
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:@(kScaleShader) options:nil error:&error];
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"hps_vs"];
        d.fragmentFunction = [library newFunctionWithName:@"hps_fs"];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        g_video.pipeline = library ? [device newRenderPipelineStateWithDescriptor:d error:&error] : nil;
        MTLSamplerDescriptor *s = [MTLSamplerDescriptor new];
        s.minFilter = MTLSamplerMinMagFilterLinear;
        s.magFilter = MTLSamplerMinMagFilterLinear;
        g_video.sampler = [device newSamplerStateWithDescriptor:s];
        CVMetalTextureCacheCreate(nullptr, nullptr, device, nullptr, &g_video.texture_cache);
        if (!g_video.pipeline || !g_video.texture_cache) {
            slog(@"no picture scaler (%@)", error.localizedDescription ?: @"");
            g_video.failed = true;
            return;
        }
    }
    if (width != g_video.width || height != g_video.height || !g_video.session) {
        g_video.busy = true;
        dispatch_async(g_video.queue, ^{
            if (!make_session(width, height)) slog(@"no video encoder for %dx%d", width, height);
            g_video.busy = false;
        });
        return;
    }
    CVPixelBufferRef pixels = nullptr;
    if (CVPixelBufferPoolCreatePixelBuffer(nullptr, g_video.pool, &pixels) != kCVReturnSuccess) return;
    CVMetalTextureRef cv_texture = draw_into(command_buffer, source, pixels, crop);
    if (!cv_texture) {
        CVPixelBufferRelease(pixels);
        return;
    }
    // Once a second, also a small copy of the whole picture, to measure its black bars.
    if (now >= g_video.next_measure && !g_video.measuring.load()) {
        g_video.next_measure = now + 1;
        const int mw = 320, mh = std::max(32, int(320.0 * source.height / source.width) & ~1);
        CVPixelBufferRef small = nullptr;
        NSDictionary *attributes = @{(__bridge NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
                                     (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}};
        if (CVPixelBufferCreate(nullptr, mw, mh, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes, &small) ==
            kCVReturnSuccess) {
            const float whole[4] = {0, 0, 1, 1};
            if (CVMetalTextureRef small_texture = draw_into(command_buffer, source, small, whole)) {
                g_video.measuring = true;
                [command_buffer addCompletedHandler:^(id<MTLCommandBuffer> done) {
                    CFRelease(small_texture);
                    const bool ok = done.status == MTLCommandBufferStatusCompleted;
                    dispatch_async(g_video.queue, ^{
                        if (ok) measure_bars(small);
                        CVPixelBufferRelease(small);
                        g_video.measuring = false;
                    });
                }];
            } else {
                CVPixelBufferRelease(small);
            }
        }
    }

    g_video.last_capture = now;
    g_video.in_flight.fetch_add(1);
    const CMTime pts = CMTimeMakeWithSeconds(now, 1000000);
    [command_buffer addCompletedHandler:^(id<MTLCommandBuffer> done) {
        CFRelease(cv_texture);
        const bool drawn = done.status == MTLCommandBufferStatusCompleted;
        dispatch_async(g_video.queue, ^{
            VTCompressionSessionRef session = g_video.session;
            if (!drawn || !session || int(CVPixelBufferGetWidth(pixels)) != g_video.width ||
                int(CVPixelBufferGetHeight(pixels)) != g_video.height) {
                g_video.in_flight.fetch_sub(1);
                CVPixelBufferRelease(pixels);
                return;
            }
            NSDictionary *options = nil;
            if (g_video.force_key.exchange(false)) options = @{(__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame : @YES};
            if (VTCompressionSessionEncodeFrame(session, pixels, pts, kCMTimeInvalid, (__bridge CFDictionaryRef)options, nullptr,
                                                nullptr) != noErr)
                g_video.in_flight.fetch_sub(1);
            CVPixelBufferRelease(pixels);
        });
    }];
}

// A guest's report each second: lower the bitrate on any loss, raise it again after 3 clean seconds. With the
// newest frame it showed, the whole picture delay: (now - capture) - (time since shown) - half the round trip.
void loss_report(int from, const uint8_t *p, size_t n) {
    const uint32_t shown = get<uint32_t>(p + 1), lost = get<uint32_t>(p + 5);
    if (n >= 17) {
        const uint32_t captured = get<uint32_t>(p + 9), held = get<uint32_t>(p + 13);
        const int rtt = HelixPlayRoundTrip(from);
        if (captured && rtt >= 0) {
            const int64_t delay = int64_t(ms_of(now_seconds())) - int64_t(captured) - int64_t(held) - rtt / 2;
            if (delay >= 0 && delay < 5000) g_stats.picture_delay_ms = int32_t(delay);
        }
    }
    dispatch_async(g_video.queue, ^{
        int bitrate = g_video.bitrate.load();
        if (lost > 0) {
            bitrate = std::max(2'000'000, int(bitrate * (lost > shown / 10 ? 0.6 : 0.8)));
            g_video.clean_seconds = 0;
        } else if (++g_video.clean_seconds >= 3 && shown > 0) {
            bitrate = std::min(10'000'000, int(bitrate * 1.1));
            g_video.clean_seconds = 0;
        }
        if (bitrate != g_video.bitrate.load()) {
            g_video.adapted = true;
            g_video.bitrate = bitrate;
            if (g_video.session) apply_bitrate(g_video.session, bitrate);
            slog(@"bitrate %.1f Mbps (guest: %u frames, %u lost)", bitrate / 1e6, shown, lost);
        }
    });
}

// The starting bitrate from the round trip, once Helix knows it: short is the same Wi-Fi, long is Tailscale.
void bitrate_from_round_trip(int player) {
    const int rtt = HelixPlayRoundTrip(player);
    if (rtt < 0) return;
    dispatch_async(g_video.queue, ^{
        if (g_video.adapted) return;
        const int bitrate = rtt < 15 ? 8'000'000 : rtt < 40 ? 6'000'000 : rtt < 80 ? 4'000'000 : 3'000'000;
        slog(@"round trip to player %d: %d ms; starting at %.1f Mbps", player + 1, rtt, bitrate / 1e6);
        if (bitrate == g_video.bitrate.load()) return;
        g_video.bitrate = bitrate;
        if (g_video.session) apply_bitrate(g_video.session, bitrate);
    });
}

// MARK: Host: the present hook

// Drawables must be readable to be copied: a game's CAMetalLayer is framebufferOnly by default.
IMP g_orig_next_drawable, g_orig_set_framebuffer_only;
std::mutex g_swizzled_mutex;
std::vector<Class> g_swizzled_buffers;
std::map<Class, std::map<SEL, IMP>> g_present_imps;

void hook_command_buffer_class(Class cls);

id hps_next_drawable(CAMetalLayer *self, SEL _cmd) {
    if (self.framebufferOnly) ((void (*)(id, SEL, BOOL))g_orig_set_framebuffer_only)(self, @selector(setFramebufferOnly:), NO);
    static std::atomic<bool> looked{false};
    if (!looked.exchange(true) && self.device) {
        // The device's command buffer class (and the debug wrapper's, if validation is on) gets the present hook.
        id<MTLCommandQueue> queue = [self.device newCommandQueue];
        id<MTLCommandBuffer> buffer = [queue commandBuffer];
        if (buffer) hook_command_buffer_class(object_getClass(buffer));
        id<MTLCommandBuffer> unretained = [queue commandBufferWithUnretainedReferences];
        if (unretained) hook_command_buffer_class(object_getClass(unretained));
    }
    return ((id(*)(id, SEL))g_orig_next_drawable)(self, _cmd);
}

void hps_set_framebuffer_only(CAMetalLayer *self, SEL _cmd, BOOL value) {
    ((void (*)(id, SEL, BOOL))g_orig_set_framebuffer_only)(self, _cmd, NO);
}

IMP present_imp(id self, SEL sel) {
    std::lock_guard<std::mutex> lock(g_swizzled_mutex);
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
        auto it = g_present_imps.find(c);
        if (it != g_present_imps.end()) {
            auto m = it->second.find(sel);
            if (m != it->second.end()) return m->second;
        }
    }
    return nullptr;
}

void tap_drawable(id<MTLCommandBuffer> buffer, id drawable) {
    if (g_manual_video.load() || !g_host_ready.load()) return;
    if (![drawable respondsToSelector:@selector(texture)]) return;
    picture_tap(buffer, ((id<CAMetalDrawable>)drawable).texture);
}

void hps_present(id self, SEL sel, id drawable) {
    tap_drawable(self, drawable);
    if (IMP imp = present_imp(self, sel)) ((void (*)(id, SEL, id))imp)(self, sel, drawable);
}
void hps_present_at(id self, SEL sel, id drawable, CFTimeInterval at) {
    tap_drawable(self, drawable);
    if (IMP imp = present_imp(self, sel)) ((void (*)(id, SEL, id, CFTimeInterval))imp)(self, sel, drawable, at);
}
void hps_present_after(id self, SEL sel, id drawable, CFTimeInterval after) {
    tap_drawable(self, drawable);
    if (IMP imp = present_imp(self, sel)) ((void (*)(id, SEL, id, CFTimeInterval))imp)(self, sel, drawable, after);
}

void hook_command_buffer_class(Class cls) {
    std::lock_guard<std::mutex> lock(g_swizzled_mutex);
    if (std::find(g_swizzled_buffers.begin(), g_swizzled_buffers.end(), cls) != g_swizzled_buffers.end()) return;
    g_swizzled_buffers.push_back(cls);
    struct Hook { SEL sel; IMP imp; };
    const Hook hooks[] = {{@selector(presentDrawable:), (IMP)hps_present},
                          {@selector(presentDrawable:atTime:), (IMP)hps_present_at},
                          {@selector(presentDrawable:afterMinimumDuration:), (IMP)hps_present_after}};
    int hooked = 0;
    for (const Hook &h : hooks) {
        Method m = class_getInstanceMethod(cls, h.sel);
        if (!m) continue;
        // Added on this class itself (never replacing a superclass's method for every subclass).
        IMP original = method_getImplementation(m);
        if (class_addMethod(cls, h.sel, h.imp, method_getTypeEncoding(m))) {
            g_present_imps[cls][h.sel] = original;
        } else {
            g_present_imps[cls][h.sel] = method_setImplementation(m, h.imp);
        }
        ++hooked;
    }
    HelixPlayTogetherLog(@"stream: present hook on %s (%d methods)", class_getName(cls), hooked);
}

void install_picture_hooks() {
    Class layer = NSClassFromString(@"CAMetalLayer");
    if (!layer) return;
    Method next = class_getInstanceMethod(layer, @selector(nextDrawable));
    Method fbo = class_getInstanceMethod(layer, @selector(setFramebufferOnly:));
    if (!next || !fbo) return;
    g_orig_set_framebuffer_only = method_setImplementation(fbo, (IMP)hps_set_framebuffer_only);
    g_orig_next_drawable = method_setImplementation(next, (IMP)hps_next_drawable);
}

// MARK: - Host: sound

struct AudioEncoder {
    dispatch_queue_t queue;
    AudioConverterRef converter = nullptr;
    double rate = 0;             // the game's sample rate (what the taps deliver)
    UInt32 frames_per_packet = 480;
    std::vector<float> pcm;      // interleaved stereo waiting for a whole packet
    double pcm_time = 0;         // capture time of pcm's first frame
    std::vector<uint8_t> cookie;
    uint32_t sequence = 0;
} g_audio_out;

std::atomic<uintptr_t> g_audio_source{0};  // the first tap that delivers sound is the one streamed

struct Feed { const float *data; UInt32 frames; };

OSStatus feed_pcm(AudioConverterRef, UInt32 *packets, AudioBufferList *io, AudioStreamPacketDescription **, void *user) {
    Feed *feed = static_cast<Feed *>(user);
    if (feed->frames == 0) {
        *packets = 0;
        return 1;  // nothing more now: the converter keeps what it has
    }
    const UInt32 n = std::min(*packets, feed->frames);
    io->mNumberBuffers = 1;
    io->mBuffers[0].mData = const_cast<float *>(feed->data);
    io->mBuffers[0].mDataByteSize = n * 8;
    io->mBuffers[0].mNumberChannels = 2;
    feed->data += n * 2;
    feed->frames -= n;
    *packets = n;
    return noErr;
}

void send_cookie(int player) {
    if (g_audio_out.cookie.empty()) return;
    std::vector<uint8_t> message;
    put<uint8_t>(message, kAudioCookie);
    message.insert(message.end(), g_audio_out.cookie.begin(), g_audio_out.cookie.end());
    HelixPlaySendControl(player, message.data(), message.size());
}

// The audio queue: an AAC-ELD encoder for the game's rate (48 kHz out, or the game's own if it can't convert).
bool make_audio_encoder(double rate) {
    if (g_audio_out.converter) {
        AudioConverterDispose(g_audio_out.converter);
        g_audio_out.converter = nullptr;
    }
    AudioStreamBasicDescription in = {};
    in.mSampleRate = rate;
    in.mFormatID = kAudioFormatLinearPCM;
    in.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    in.mBytesPerPacket = 8;
    in.mFramesPerPacket = 1;
    in.mBytesPerFrame = 8;
    in.mChannelsPerFrame = 2;
    in.mBitsPerChannel = 32;
    AudioStreamBasicDescription out = {};
    out.mFormatID = kAudioFormatMPEG4AAC_ELD;
    out.mChannelsPerFrame = 2;
    bool made = false;
    for (double out_rate : {48000.0, rate}) {
        for (UInt32 fpp : {480u, 0u}) {
            out.mSampleRate = out_rate;
            out.mFramesPerPacket = fpp;
            if (AudioConverterNew(&in, &out, &g_audio_out.converter) == noErr) { made = true; break; }
        }
        if (made) break;
    }
    if (!made) {
        slog(@"no AAC-ELD encoder for %.0f Hz", rate);
        return false;
    }
    UInt32 bitrate = 96000;
    AudioConverterSetProperty(g_audio_out.converter, kAudioConverterEncodeBitRate, sizeof(bitrate), &bitrate);
    UInt32 size = sizeof(out);
    AudioConverterGetProperty(g_audio_out.converter, kAudioConverterCurrentOutputStreamDescription, &size, &out);
    g_audio_out.frames_per_packet = 480;  // input frames fed per packet; the converter buffers the rest
    UInt32 cookie_size = 0;
    g_audio_out.cookie.clear();
    if (AudioConverterGetPropertyInfo(g_audio_out.converter, kAudioConverterCompressionMagicCookie, &cookie_size, nullptr) == noErr &&
        cookie_size) {
        g_audio_out.cookie.resize(cookie_size);
        AudioConverterGetProperty(g_audio_out.converter, kAudioConverterCompressionMagicCookie, &cookie_size, g_audio_out.cookie.data());
        g_audio_out.cookie.resize(cookie_size);
    }
    g_audio_out.rate = rate;
    g_audio_out.pcm.clear();
    slog(@"sound: the game's %.0f Hz as AAC-ELD %.0f Hz, 96 kbps", rate, out.mSampleRate);
    if (g_guests.load() > 0) send_cookie(HELIX_PLAY_EVERYONE);
    return true;
}

void encode_audio() {
    const UInt32 fpp = g_audio_out.frames_per_packet;
    uint8_t packet[kMaxData];
    while (g_audio_out.pcm.size() / 2 >= fpp) {
        Feed feed{g_audio_out.pcm.data(), fpp};
        UInt32 packets = 1;
        AudioStreamPacketDescription description = {};
        AudioBufferList list;
        list.mNumberBuffers = 1;
        list.mBuffers[0].mNumberChannels = 2;
        list.mBuffers[0].mDataByteSize = kMaxData - kAudioHeader;
        list.mBuffers[0].mData = packet + kAudioHeader;
        const uint32_t captured = ms_of(g_audio_out.pcm_time);
        const OSStatus status = AudioConverterFillComplexBuffer(g_audio_out.converter, feed_pcm, &feed, &packets, &list, &description);
        const UInt32 consumed = fpp - feed.frames;
        g_audio_out.pcm.erase(g_audio_out.pcm.begin(), g_audio_out.pcm.begin() + consumed * 2);
        g_audio_out.pcm_time += consumed / g_audio_out.rate;
        if (packets == 1 && list.mBuffers[0].mDataByteSize) {
            packet[0] = kAudio;
            packet[1] = packet[2] = packet[3] = 0;
            const uint32_t sequence = ++g_audio_out.sequence;
            std::memcpy(packet + 4, &sequence, 4);
            std::memcpy(packet + 8, &captured, 4);
            HelixPlaySendData(HELIX_PLAY_EVERYONE, packet, kAudioHeader + list.mBuffers[0].mDataByteSize);
            g_stats.audio_packets.fetch_add(1, std::memory_order_relaxed);
        }
        if (consumed == 0 || (status != noErr && status != 1)) break;
    }
}

// Any audio thread: interleaved stereo float at `rate`, copied and encoded on the audio queue.
void sound_tap(uintptr_t source, const float *stereo, uint32_t frames, double rate) {
    if (g_guests.load(std::memory_order_relaxed) == 0 || g_paused.load(std::memory_order_relaxed) || !frames || rate < 8000) return;
    uintptr_t expected = 0;
    if (!g_audio_source.compare_exchange_strong(expected, source) && expected != source) return;
    const double captured = now_seconds();
    NSData *copy = [NSData dataWithBytes:stereo length:frames * 8];
    dispatch_async(g_audio_out.queue, ^{
        if (rate != g_audio_out.rate && !make_audio_encoder(rate)) return;
        if (!g_audio_out.converter) return;
        if (g_audio_out.pcm.empty()) g_audio_out.pcm_time = captured;
        const float *p = static_cast<const float *>(copy.bytes);
        g_audio_out.pcm.insert(g_audio_out.pcm.end(), p, p + copy.length / 4);
        if (g_audio_out.pcm.size() > size_t(rate) * 2) {  // never more than a second behind
            g_audio_out.pcm.clear();
            g_audio_out.pcm_time = captured;
        }
        encode_audio();
    });
}

// Whatever linear PCM the game makes, as interleaved stereo float. Returns the frames written.
uint32_t to_stereo(const AudioBufferList *list, const AudioStreamBasicDescription &f, uint32_t frames, float *out, uint32_t capacity) {
    if (f.mFormatID != kAudioFormatLinearPCM || !list || !list->mNumberBuffers || !f.mChannelsPerFrame) return 0;
    frames = std::min(frames, capacity);
    const bool is_float = f.mFormatFlags & kAudioFormatFlagIsFloat;
    const bool interleaved = !(f.mFormatFlags & kAudioFormatFlagIsNonInterleaved);
    const UInt32 bits = f.mBitsPerChannel;
    const UInt32 channels = f.mChannelsPerFrame;
    auto sample = [&](const void *base, size_t index) -> float {
        if (is_float && bits == 32) return static_cast<const float *>(base)[index];
        if (!is_float && bits == 16) return static_cast<const int16_t *>(base)[index] / 32768.0f;
        if (!is_float && bits == 32) return static_cast<const int32_t *>(base)[index] / 2147483648.0f;
        return 0;
    };
    if (!(is_float && bits == 32) && !(!is_float && (bits == 16 || bits == 32))) return 0;
    for (uint32_t i = 0; i < frames; ++i) {
        float l, r;
        if (interleaved) {
            const void *base = list->mBuffers[0].mData;
            if (!base) return 0;
            l = sample(base, size_t(i) * channels);
            r = channels > 1 ? sample(base, size_t(i) * channels + 1) : l;
        } else {
            const void *left = list->mBuffers[0].mData;
            const void *right = list->mNumberBuffers > 1 ? list->mBuffers[1].mData : left;
            if (!left || !right) return 0;
            l = sample(left, i);
            r = sample(right, i);
        }
        out[i * 2] = l;
        out[i * 2 + 1] = r;
    }
    return frames;
}

// RemoteIO: the game's render callback, wrapped. Called with the game's own refCon through ours.
struct RenderSlot {
    AudioUnit unit = nullptr;
    AURenderCallback proc = nullptr;
    void *refcon = nullptr;
    AudioStreamBasicDescription format{};
    std::atomic<bool> format_known{false};
};
RenderSlot g_render_slots[8];
std::mutex g_render_mutex;
OSStatus (*g_orig_set_property)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);

OSStatus hps_render(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames,
                    AudioBufferList *data) {
    RenderSlot *slot = static_cast<RenderSlot *>(ref);
    const OSStatus status = slot->proc ? slot->proc(slot->refcon, flags, ts, bus, frames, data) : noErr;
    if (status != noErr || g_guests.load(std::memory_order_relaxed) == 0 || g_manual_audio.load(std::memory_order_relaxed)) return status;
    if (!slot->format_known.load(std::memory_order_acquire)) {
        UInt32 size = sizeof(slot->format);
        if (AudioUnitGetProperty(slot->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &slot->format, &size) != noErr)
            return status;
        slot->format_known.store(true, std::memory_order_release);
    }
    static thread_local float stereo[8192 * 2];
    const bool silent = flags && (*flags & kAudioUnitRenderAction_OutputIsSilence);
    uint32_t n;
    if (silent) {
        n = std::min<uint32_t>(frames, 8192);
        std::memset(stereo, 0, n * 8);
    } else {
        n = to_stereo(data, slot->format, frames, stereo, 8192);
    }
    if (n) sound_tap(uintptr_t(slot->unit), stereo, n, slot->format.mSampleRate);
    return status;
}

OSStatus hps_set_property(AudioUnit unit, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement element, const void *data,
                          UInt32 size) {
    if (id == kAudioUnitProperty_SetRenderCallback && data && size >= sizeof(AURenderCallbackStruct) && element == 0) {
        AudioComponentDescription d = {};
        AudioComponentGetDescription(AudioComponentInstanceGetComponent(unit), &d);
        if (d.componentType == kAudioUnitType_Output) {
            const AURenderCallbackStruct *game = static_cast<const AURenderCallbackStruct *>(data);
            std::lock_guard<std::mutex> lock(g_render_mutex);
            RenderSlot *slot = nullptr;
            for (RenderSlot &s : g_render_slots)
                if (s.unit == unit) { slot = &s; break; }
            if (!slot)
                for (RenderSlot &s : g_render_slots)
                    if (!s.unit) { slot = &s; break; }
            if (slot && game->inputProc) {
                slot->unit = unit;
                slot->proc = game->inputProc;
                slot->refcon = game->inputProcRefCon;
                slot->format_known = false;
                AURenderCallbackStruct ours = {hps_render, slot};
                HelixPlayTogetherLog(@"stream: sound from the game's output unit");
                return g_orig_set_property(unit, id, scope, element, &ours, sizeof ours);
            }
        }
    }
    if (id == kAudioUnitProperty_StreamFormat) {
        std::lock_guard<std::mutex> lock(g_render_mutex);
        for (RenderSlot &s : g_render_slots)
            if (s.unit == unit) s.format_known = false;
    }
    return g_orig_set_property(unit, id, scope, element, data, size);
}

// AudioQueue (SDL on iOS): each buffer the game fills, as it's queued.
OSStatus (*g_orig_enqueue)(AudioQueueRef, AudioQueueBufferRef, UInt32, const AudioStreamPacketDescription *);
std::mutex g_queue_mutex;
std::map<AudioQueueRef, AudioStreamBasicDescription> g_queue_formats;

OSStatus hps_enqueue(AudioQueueRef queue, AudioQueueBufferRef buffer, UInt32 descriptions, const AudioStreamPacketDescription *packets) {
    if (buffer && buffer->mAudioDataByteSize && g_guests.load(std::memory_order_relaxed) > 0 && !g_manual_audio.load(std::memory_order_relaxed)) {
        AudioStreamBasicDescription f{};
        bool known = false;
        {
            std::lock_guard<std::mutex> lock(g_queue_mutex);
            auto it = g_queue_formats.find(queue);
            if (it != g_queue_formats.end()) { f = it->second; known = true; }
        }
        if (!known) {
            UInt32 size = sizeof(f);
            if (AudioQueueGetProperty(queue, kAudioQueueProperty_StreamDescription, &f, &size) == noErr) {
                std::lock_guard<std::mutex> lock(g_queue_mutex);
                g_queue_formats[queue] = f;
                known = true;
            }
        }
        if (known && f.mFormatID == kAudioFormatLinearPCM && f.mBytesPerFrame) {
            AudioBufferList list;
            list.mNumberBuffers = 1;
            list.mBuffers[0].mNumberChannels = f.mChannelsPerFrame;
            list.mBuffers[0].mDataByteSize = buffer->mAudioDataByteSize;
            list.mBuffers[0].mData = buffer->mAudioData;
            AudioStreamBasicDescription interleaved = f;
            interleaved.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved;
            static thread_local float stereo[8192 * 2];
            const uint32_t frames = buffer->mAudioDataByteSize / f.mBytesPerFrame;
            const uint32_t n = to_stereo(&list, interleaved, frames, stereo, 8192);
            if (n) sound_tap(uintptr_t(queue), stereo, n, f.mSampleRate);
        }
    }
    return g_orig_enqueue(queue, buffer, descriptions, packets);
}

void install_sound_hooks() {
    g_orig_set_property = AudioUnitSetProperty;
    g_orig_enqueue = AudioQueueEnqueueBuffer;
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, (void *)AudioUnitSetProperty, (void *)hps_set_property, nullptr);
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, (void *)AudioQueueEnqueueBuffer, (void *)hps_enqueue, nullptr);
}

// MARK: - Host: guests' controllers

// GameController is only touched once the game has loaded it (Helix never loads it first: a game that waits for
// controller announcements would miss them). A game that never loads it doesn't read controllers anyway.
struct RemotePad {
    id controller;             // GCController, made with +controllerWithExtendedGamepad
    uint32_t sequence = 0;
    double received = 0;
    uint8_t state[12] = {};
    bool neutral = true;
};
std::mutex g_pads_mutex;
RemotePad g_pads[4];
const uint8_t kNeutral[12] = {};
dispatch_source_t g_pad_watch;

NSString *gc_constant(const char *symbol) {
    NSString *const *value = (NSString *const *)dlsym(RTLD_DEFAULT, symbol);
    return value && *value ? *value : @(symbol);
}

id msg(id target, const char *selector) {
    SEL sel = sel_registerName(selector);
    return [target respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

void set_button(id pad, const char *name, bool down) {
    id button = msg(pad, name);
    SEL sel = @selector(setValue:);
    if (button && [button respondsToSelector:sel]) ((void (*)(id, SEL, float))objc_msgSend)(button, sel, down ? 1.0f : 0.0f);
}
void set_trigger(id pad, const char *name, uint8_t value) {
    id button = msg(pad, name);
    SEL sel = @selector(setValue:);
    if (button && [button respondsToSelector:sel]) ((void (*)(id, SEL, float))objc_msgSend)(button, sel, value / 255.0f);
}
void set_stick(id pad, const char *name, float x, float y) {
    id stick = msg(pad, name);
    SEL sel = sel_registerName("setValueForXAxis:yAxis:");
    if (stick && [stick respondsToSelector:sel]) ((void (*)(id, SEL, float, float))objc_msgSend)(stick, sel, x, y);
}

// Main queue: the state into the virtual controller's elements.
void apply_pad(id controller, const uint8_t *s) {
    id pad = msg(controller, "extendedGamepad");
    if (!pad) return;
    const uint16_t b = get<uint16_t>(s);
    set_button(pad, "buttonA", b & kA);
    set_button(pad, "buttonB", b & kB);
    set_button(pad, "buttonX", b & kX);
    set_button(pad, "buttonY", b & kY);
    set_button(pad, "leftShoulder", b & kLB);
    set_button(pad, "rightShoulder", b & kRB);
    set_button(pad, "buttonMenu", b & kMenu);
    set_button(pad, "buttonOptions", b & kOptions);
    set_button(pad, "leftThumbstickButton", b & kL3);
    set_button(pad, "rightThumbstickButton", b & kR3);
    set_trigger(pad, "leftTrigger", s[2]);
    set_trigger(pad, "rightTrigger", s[3]);
    set_stick(pad, "dpad", (b & kRight ? 1.f : 0.f) - (b & kLeft ? 1.f : 0.f), (b & kUp ? 1.f : 0.f) - (b & kDown ? 1.f : 0.f));
    set_stick(pad, "leftThumbstick", get<int16_t>(s + 4) / 32767.0f, get<int16_t>(s + 6) / 32767.0f);
    set_stick(pad, "rightThumbstick", get<int16_t>(s + 8) / 32767.0f, get<int16_t>(s + 10) / 32767.0f);
}

// SDL (and libraries like it) clear playerIndex to "unset" as a pad connects, read it back to pick the player,
// and fall back to the lowest free number: so a guest's pad became player 1. A guest's pad keeps its slot instead:
// it lives in a small subclass whose setPlayerIndex: turns "unset" into the slot. Real numbers still go through.
const void *kHPSSlotKey = &kHPSSlotKey;

void hps_set_player_index(id self, SEL _cmd, NSInteger index) {
    if (index < 0) {
        NSNumber *slot = objc_getAssociatedObject(self, kHPSSlotKey);
        if (slot) index = slot.integerValue;
    }
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    ((void (*)(struct objc_super *, SEL, NSInteger))objc_msgSendSuper)(&sup, _cmd, index);
}

void keep_slot(id controller, int slot) {
    Class base = object_getClass(controller);
    NSString *name = [NSString stringWithFormat:@"HelixPlayPad_%s", class_getName(base)];
    Class sub = NSClassFromString(name);
    if (!sub) {
        sub = objc_allocateClassPair(base, name.UTF8String, 0);
        if (!sub) return;
        Method m = class_getInstanceMethod(base, sel_registerName("setPlayerIndex:"));
        if (!m) { objc_disposeClassPair(sub); return; }
        class_addMethod(sub, sel_registerName("setPlayerIndex:"), (IMP)hps_set_player_index, method_getTypeEncoding(m));
        objc_registerClassPair(sub);
    }
    objc_setAssociatedObject(controller, kHPSSlotKey, @(slot), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    object_setClass(controller, sub);
}

// Main queue: a guest's controller appears to the game as a new one with its slot as playerIndex.
id make_controller(int slot) {
    Class gc = NSClassFromString(@"GCController");
    if (!gc) return nil;  // the game hasn't loaded GameController: it doesn't read controllers
    SEL make = sel_registerName("controllerWithExtendedGamepad");
    if (![gc respondsToSelector:make]) return nil;
    id controller = ((id (*)(id, SEL))objc_msgSend)(gc, make);
    if (!controller) return nil;
    SEL index = sel_registerName("setPlayerIndex:");
    keep_slot(controller, slot);  // before anything reads it: SDL clears it on connect
    if ([controller respondsToSelector:index]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(controller, index, slot);  // GCControllerPlayerIndex: 0 = player 1
    // Also named "Helix Player N", for games that seat pads by name.
    SEL vendor = sel_registerName("setVendorName:");
    if ([controller respondsToSelector:vendor])
        ((void (*)(id, SEL, id))objc_msgSend)(controller, vendor, [NSString stringWithFormat:@"Helix Player %d", slot + 1]);
    [NSNotificationCenter.defaultCenter postNotificationName:gc_constant("GCControllerDidConnectNotification") object:controller];
    slog(@"player %d's controller connected to the game (playerIndex %d)", slot + 1, slot);
    return controller;
}

void drop_controller(int slot) {
    id controller;
    {
        std::lock_guard<std::mutex> lock(g_pads_mutex);
        controller = g_pads[slot].controller;
        g_pads[slot] = RemotePad{};
    }
    if (!controller) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        apply_pad(controller, kNeutral);
        [NSNotificationCenter.defaultCenter postNotificationName:gc_constant("GCControllerDidDisconnectNotification") object:controller];
        slog(@"player %d's controller disconnected", slot + 1);
    });
}

void pad_received(int from, const uint8_t *p, size_t n) {
    if (from < 1 || from > 3 || n < 8) return;
    const int count = std::min<int>(p[1], int((n - 8) / 12));
    if (count < 1) return;
    const uint32_t newest = get<uint32_t>(p + 4);
    std::lock_guard<std::mutex> lock(g_pads_mutex);
    RemotePad &slot = g_pads[from];
    if (slot.sequence && int32_t(newest - slot.sequence) <= 0) return;  // older than what the game has
    std::memcpy(slot.state, p + 8, 12);                                  // the newest state wins
    slot.sequence = newest;
    slot.received = now_seconds();
    slot.neutral = false;
    g_stats.pads.fetch_add(1, std::memory_order_relaxed);
    uint8_t state[12];
    std::memcpy(state, slot.state, 12);
    NSData *copy = [NSData dataWithBytes:state length:12];
    const bool needs_controller = !slot.controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        id controller;
        {
            std::lock_guard<std::mutex> lock2(g_pads_mutex);
            if (needs_controller && !g_pads[from].controller) g_pads[from].controller = make_controller(from);
            controller = g_pads[from].controller;
        }
        if (controller) apply_pad(controller, static_cast<const uint8_t *>(copy.bytes));
    });
}

// Nothing from a guest for a quarter of a second (its network stalled): hands off, rather than P2 running on.
void start_pad_watch() {
    if (g_pad_watch) return;
    g_pad_watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(g_pad_watch, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, NSEC_PER_SEC / 100);
    dispatch_source_set_event_handler(g_pad_watch, ^{
        const double now = now_seconds();
        for (int i = 1; i < 4; ++i) {
            id controller = nil;
            {
                std::lock_guard<std::mutex> lock(g_pads_mutex);
                RemotePad &slot = g_pads[i];
                if (slot.controller && !slot.neutral && now - slot.received > 0.25) {
                    slot.neutral = true;
                    controller = slot.controller;
                }
            }
            if (controller) apply_pad(controller, kNeutral);
        }
    });
    dispatch_resume(g_pad_watch);
}

void send_hello(int player) {
    std::vector<uint8_t> hello;
    put<uint8_t>(hello, kHello);
    put<uint32_t>(hello, kProtocol);
    put<uint8_t>(hello, uint8_t(g_players.load()));
    const std::string build = helix_build();
    hello.insert(hello.end(), build.begin(), build.end());
    HelixPlaySendControl(player, hello.data(), hello.size());
    const uint8_t slot[2] = {kSlot, uint8_t(std::min(player, 3))};
    HelixPlaySendControl(player, slot, 2);
    const uint8_t pause[2] = {kPause, uint8_t(g_paused.load() ? 1 : 0)};
    HelixPlaySendControl(player, pause, 2);
    dispatch_async(g_audio_out.queue, ^{ send_cookie(player); });
    g_video.force_key = true;
}

// MARK: - Guest: clock

std::mutex g_clock_mutex;
int64_t g_offset_floor = INT64_MAX, g_offset_next = INT64_MAX;
double g_offset_renew = 0;

int64_t lateness(uint32_t captured) {
    const double now = now_seconds();
    const int64_t offset = int64_t(ms_of(now)) - int64_t(captured);
    std::lock_guard<std::mutex> lock(g_clock_mutex);
    g_offset_next = std::min(g_offset_next, offset);
    if (g_offset_floor == INT64_MAX || offset < g_offset_floor) g_offset_floor = offset;
    if (now >= g_offset_renew) {
        if (g_offset_renew != 0) g_offset_floor = g_offset_next;
        g_offset_next = INT64_MAX;
        g_offset_renew = now + 10;
    }
    return offset - g_offset_floor;
}

// MARK: Guest: picture

struct Assembly {
    uint8_t codec = 0;
    bool key = false;
    uint16_t count = 0, received = 0;
    uint32_t captured = 0;
    std::vector<uint8_t> bytes;
    std::vector<bool> have;
    size_t last_size = 0;
    double first = 0;
};

struct Viewer {
    dispatch_queue_t video_queue;
    std::map<uint32_t, Assembly> frames;
    uint32_t next = 0;
    bool waiting_key = true;
    double key_requested = 0;
    uint8_t codec = 0;
    CMVideoFormatDescriptionRef format = nullptr;
    AVSampleBufferDisplayLayer *layer;
    uint32_t shown = 0, lost = 0;
    uint32_t last_captured = 0;
    double last_shown_at = 0;
    double report_at = 0;
    bool any_picture = false;
} g_view;

void request_key() {
    const double now = now_seconds();
    if (now - g_view.key_requested < 0.25) return;
    g_view.key_requested = now;
    const uint8_t message = kKeyRequest;
    HelixPlaySendControl(0, &message, 1);
    g_stats.key_requests.fetch_add(1, std::memory_order_relaxed);
}

void show_frame(const Assembly &a) {
    const uint8_t *p = a.bytes.data();
    size_t n = a.bytes.size();
    if (a.key) {
        if (n < 1) return;
        const size_t sets = p[0];
        size_t at = 1;
        std::vector<const uint8_t *> pointers;
        std::vector<size_t> sizes;
        for (size_t i = 0; i < sets; ++i) {
            if (at + 2 > n) return;
            const uint16_t size = get<uint16_t>(p + at);
            at += 2;
            if (at + size > n) return;
            pointers.push_back(p + at);
            sizes.push_back(size);
            at += size;
        }
        CMVideoFormatDescriptionRef format = nullptr;
        const OSStatus status = a.codec == kCodecHEVC
            ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(nullptr, sets, pointers.data(), sizes.data(), 4, nullptr, &format)
            : CMVideoFormatDescriptionCreateFromH264ParameterSets(nullptr, sets, pointers.data(), sizes.data(), 4, &format);
        if (status != noErr) return;
        if (g_view.format) CFRelease(g_view.format);
        g_view.format = format;
        g_view.codec = a.codec;
        p += at;
        n -= at;
    }
    if (!g_view.format || n == 0) return;
    CMBlockBufferRef block = nullptr;
    if (CMBlockBufferCreateWithMemoryBlock(nullptr, nullptr, n, nullptr, nullptr, 0, n, 0, &block) != noErr) return;
    CMBlockBufferReplaceDataBytes(p, block, 0, n);
    CMSampleBufferRef sample = nullptr;
    const size_t sample_size = n;
    CMSampleBufferCreateReady(nullptr, block, g_view.format, 1, 0, nullptr, 1, &sample_size, &sample);
    CFRelease(block);
    if (!sample) return;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    CFMutableDictionaryRef first = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
    CFDictionarySetValue(first, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    AVSampleBufferVideoRenderer *renderer = g_view.layer.sampleBufferRenderer;
    if (renderer.status == AVQueuedSampleBufferRenderingStatusFailed) {
        [renderer flush];
        g_view.waiting_key = true;
        request_key();
    } else {
        [renderer enqueueSampleBuffer:sample];
        ++g_view.shown;
        g_view.last_captured = a.captured;
        g_view.last_shown_at = now_seconds();
        g_stats.frames.fetch_add(1, std::memory_order_relaxed);
        if (!g_view.any_picture) {
            g_view.any_picture = true;
            dispatch_async(dispatch_get_main_queue(), ^{ viewer_status(nil); });
        }
    }
    CFRelease(sample);
}

void picture_broke() {
    ++g_view.lost;
    g_stats.frames_lost.fetch_add(1, std::memory_order_relaxed);
    g_view.waiting_key = true;
    for (auto it = g_view.frames.begin(); it != g_view.frames.end();) it = it->second.key ? std::next(it) : g_view.frames.erase(it);
    request_key();
}

void video_fragment(const uint8_t *p, size_t n) {
    if (n <= kVideoHeader) return;
    const uint8_t codec = p[1];
    const bool key = p[2] & 1;
    const uint32_t id = get<uint32_t>(p + 4);
    const uint16_t fragment = get<uint16_t>(p + 8), count = get<uint16_t>(p + 10);
    const uint32_t captured = get<uint32_t>(p + 12);
    if (count == 0 || fragment >= count) return;
    g_stats.video_packets.fetch_add(1, std::memory_order_relaxed);
    const double now = now_seconds();
    if (!g_view.waiting_key && int32_t(id - g_view.next) < 0) return;
    if (g_view.waiting_key && !key) {
        if (now - g_view.key_requested > 0.5) request_key();
        return;
    }
    Assembly &a = g_view.frames[id];
    if (a.count == 0) {
        a.codec = codec;
        a.key = key;
        a.count = count;
        a.captured = captured;
        a.bytes.resize(size_t(count) * kVideoChunk);
        a.have.assign(count, false);
        a.first = now;
    }
    if (a.count != count || a.have[fragment]) return;
    a.have[fragment] = true;
    ++a.received;
    const size_t size = n - kVideoHeader;
    std::memcpy(a.bytes.data() + size_t(fragment) * kVideoChunk, p + kVideoHeader, size);
    if (fragment == count - 1) a.last_size = size;

    for (;;) {
        auto it = g_view.waiting_key ? g_view.frames.end() : g_view.frames.find(g_view.next);
        if (g_view.waiting_key) {
            for (auto k = g_view.frames.begin(); k != g_view.frames.end(); ++k)
                if (k->second.key && k->second.received == k->second.count) it = k;
        }
        if (it == g_view.frames.end() || it->second.received != it->second.count) break;
        Assembly done = std::move(it->second);
        const uint32_t done_id = it->first;
        done.bytes.resize(size_t(done.count - 1) * kVideoChunk + done.last_size);
        g_view.frames.erase(g_view.frames.begin(), std::next(g_view.frames.find(done_id)));
        g_view.waiting_key = false;
        g_view.next = done_id + 1;
        show_frame(done);
    }
    if (!g_view.waiting_key && !g_view.frames.empty()) {
        auto oldest = g_view.frames.begin();
        const bool overtaken = int32_t(g_view.frames.rbegin()->first - g_view.next) >= 3;
        if (overtaken || now - oldest->second.first > 0.12 || (oldest->first != g_view.next && now - oldest->second.first > 0.05))
            picture_broke();
    }
    if (g_view.waiting_key)
        for (auto it = g_view.frames.begin(); it != g_view.frames.end();) it = now - it->second.first > 0.3 ? g_view.frames.erase(it) : std::next(it);
    if (now >= g_view.report_at) {
        g_view.report_at = now + 1.0;
        std::vector<uint8_t> report;
        put<uint8_t>(report, kLossReport);
        put<uint32_t>(report, g_view.shown);
        put<uint32_t>(report, g_view.lost);
        put<uint32_t>(report, g_view.last_captured);
        put<uint32_t>(report, g_view.last_shown_at > 0 ? uint32_t((now - g_view.last_shown_at) * 1000) : 0);
        HelixPlaySendControl(0, report.data(), report.size());
        g_view.shown = g_view.lost = 0;
    }
}

// MARK: Guest: sound

struct AudioPlayer {
    dispatch_queue_t queue;
    AudioConverterRef decoder = nullptr;
    double rate = 48000;
    AVAudioEngine *engine;
    static constexpr uint32_t kCapacity = 48000;  // frames
    float ring[kCapacity * 2];
    std::atomic<uint32_t> write{0}, read{0};
    std::atomic<bool> playing{false};
    uint32_t target = 0;
    std::atomic<uint32_t> floor{0};
    int64_t late_now = 0, late_before = 0;
    double late_window = 0;
    double smoothed = 0, phase = 0;
    uint64_t since_dry = 0;
    uint32_t fade = 0;
    bool started = false;
    const uint8_t *packet = nullptr;
    UInt32 packet_size = 0;
    AudioStreamPacketDescription description{};
    uint32_t last_sequence = 0;
    std::vector<uint8_t> cookie;
} *g_audio_in;

OSStatus feed_packet(AudioConverterRef, UInt32 *packets, AudioBufferList *io, AudioStreamPacketDescription **out, void *user) {
    AudioPlayer *a = static_cast<AudioPlayer *>(user);
    if (!a->packet) {
        *packets = 0;
        return 1;
    }
    io->mNumberBuffers = 1;
    io->mBuffers[0].mData = const_cast<uint8_t *>(a->packet);
    io->mBuffers[0].mDataByteSize = a->packet_size;
    io->mBuffers[0].mNumberChannels = 2;
    a->description = {0, 0, a->packet_size};
    if (out) *out = &a->description;
    *packets = 1;
    a->packet = nullptr;
    return noErr;
}

void start_audio_player();
void stop_audio_player();

// A new cookie (the host's game changed its sound): a new decoder and, at a new rate, a new player.
void audio_cookie(const uint8_t *p, size_t n) {
    std::vector<uint8_t> cookie(p, p + n);
    dispatch_async(g_audio_in->queue, ^{
        AudioPlayer *a = g_audio_in;
        if (a->decoder && cookie == a->cookie) return;
        if (a->decoder) {
            AudioConverterDispose(a->decoder);
            a->decoder = nullptr;
        }
        AudioStreamBasicDescription in = {};
        in.mSampleRate = 48000;
        in.mFormatID = kAudioFormatMPEG4AAC_ELD;
        in.mChannelsPerFrame = 2;
        UInt32 size = sizeof(in);
        AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, UInt32(cookie.size()), cookie.data(), &size, &in);
        AudioStreamBasicDescription out = {};
        out.mSampleRate = in.mSampleRate ? in.mSampleRate : 48000;
        out.mFormatID = kAudioFormatLinearPCM;
        out.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
        out.mBytesPerPacket = 8;
        out.mFramesPerPacket = 1;
        out.mBytesPerFrame = 8;
        out.mChannelsPerFrame = 2;
        out.mBitsPerChannel = 32;
        if (AudioConverterNew(&in, &out, &a->decoder) != noErr) {
            slog(@"no AAC-ELD decoder");
            return;
        }
        AudioConverterSetProperty(a->decoder, kAudioConverterDecompressionMagicCookie, UInt32(cookie.size()), cookie.data());
        a->cookie = cookie;
        a->last_sequence = 0;
        if (out.mSampleRate != a->rate) {
            a->rate = out.mSampleRate;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!g_viewer_up.load()) return;
                stop_audio_player();
                start_audio_player();
            });
        }
        slog(@"sound: %.0f Hz from the host", out.mSampleRate);
    });
}

void audio_packet(const uint8_t *p, size_t n) {
    if (n <= kAudioHeader) return;
    g_stats.audio_packets.fetch_add(1, std::memory_order_relaxed);
    std::vector<uint8_t> packet(p + kAudioHeader, p + n);
    const uint32_t sequence = get<uint32_t>(p + 4);
    const int64_t late = lateness(get<uint32_t>(p + 8));
    dispatch_async(g_audio_in->queue, ^{
        AudioPlayer *a = g_audio_in;
        if (!a->decoder) return;
        const double rate = a->rate;
        const uint32_t max_target = uint32_t(rate * 0.16);
        if (a->last_sequence && int32_t(sequence - a->last_sequence) <= 0) {
            g_stats.audio_late.fetch_add(1, std::memory_order_relaxed);
            return;
        }
        {
            const double now = now_seconds();
            if (now >= a->late_window) {
                a->late_before = a->late_now;
                a->late_now = 0;
                a->late_window = now + 10;
            }
            a->late_now = std::max(a->late_now, late);
            const int64_t worst = std::max(a->late_now, a->late_before) + 10;
            a->floor.store(uint32_t(std::min<int64_t>(worst * int64_t(rate) / 1000, max_target)), std::memory_order_relaxed);
        }
        const uint32_t missing = a->last_sequence ? sequence - a->last_sequence - 1 : 0;
        a->last_sequence = sequence;
        float pcm[2048 * 2];
        UInt32 frames = 2048;
        AudioBufferList list;
        list.mNumberBuffers = 1;
        list.mBuffers[0].mNumberChannels = 2;
        list.mBuffers[0].mDataByteSize = sizeof(pcm);
        list.mBuffers[0].mData = pcm;
        a->packet = packet.data();
        a->packet_size = UInt32(packet.size());
        AudioConverterFillComplexBuffer(a->decoder, feed_packet, a, &frames, &list, nullptr);
        a->packet = nullptr;
        uint32_t write = a->write.load(std::memory_order_relaxed);
        const uint32_t read = a->read.load(std::memory_order_acquire);
        if (missing > 0 && missing <= 5 && a->playing.load(std::memory_order_relaxed)) {
            g_stats.audio_lost.fetch_add(missing, std::memory_order_relaxed);
            const uint32_t silence = std::min<uint32_t>(missing * frames, AudioPlayer::kCapacity - (write - read));
            for (uint32_t i = 0; i < silence; ++i) {
                const uint32_t at = (write + i) % AudioPlayer::kCapacity;
                a->ring[at * 2] = a->ring[at * 2 + 1] = 0;
            }
            write += silence;
        } else if (missing > 5) {
            g_stats.audio_lost.fetch_add(missing, std::memory_order_relaxed);
        }
        if (write - read + frames > AudioPlayer::kCapacity) {
            a->write.store(write, std::memory_order_release);
            return;
        }
        for (UInt32 i = 0; i < frames; ++i) {
            const uint32_t at = (write + i) % AudioPlayer::kCapacity;
            a->ring[at * 2] = pcm[i * 2];
            a->ring[at * 2 + 1] = pcm[i * 2 + 1];
        }
        a->write.store(write + frames, std::memory_order_release);
    });
}

void start_audio_player() {
    AudioPlayer *a = g_audio_in;
    if (a->engine) return;
    const double rate = a->rate;
    // Rayman's numbers at 48 kHz, scaled to the stream's rate: start 60 ms, never under 40, up to 160.
    const uint32_t start_frames = uint32_t(rate * 0.06), min_frames = uint32_t(rate * 0.04), max_target = uint32_t(rate * 0.16);
    const uint32_t grow = uint32_t(rate * 0.02), shrink = uint32_t(rate * 0.005), trim_over = uint32_t(rate * 0.12);
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:nil];
    [session setPreferredIOBufferDuration:0.005 error:nil];
    [session setActive:YES error:nil];
    a->engine = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:^OSStatus(BOOL *silence, const AudioTimeStamp *,
                                                                                                      AVAudioFrameCount frames, AudioBufferList *out) {
        float *left = static_cast<float *>(out->mBuffers[0].mData);
        float *right = out->mNumberBuffers > 1 ? static_cast<float *>(out->mBuffers[1].mData) : left;
        uint32_t read = a->read.load(std::memory_order_relaxed);
        const uint32_t write = a->write.load(std::memory_order_acquire);
        uint32_t queued = write - read;
        const uint32_t floor = a->floor.load(std::memory_order_relaxed);
        if (a->target < floor) a->target = floor;
        if (a->target == 0) a->target = start_frames;
        g_stats.buffer_ms.store(uint32_t(queued * 1000 / rate), std::memory_order_relaxed);
        g_stats.audio_target_ms.store(uint32_t(a->target * 1000 / rate), std::memory_order_relaxed);
        auto quiet = [&] {
            std::memset(left, 0, frames * 4);
            if (right != left) std::memset(right, 0, frames * 4);
        };
        if (!a->playing.load(std::memory_order_relaxed)) {
            if (a->started) g_stats.audio_gap_frames.fetch_add(frames, std::memory_order_relaxed);
            if (queued < a->target) {
                quiet();
                *silence = YES;
                return noErr;
            }
            a->playing.store(true, std::memory_order_relaxed);
            a->started = true;
            a->smoothed = queued;
            a->phase = 0;
            a->fade = 96;
        }
        if (queued > a->target + trim_over) {
            g_stats.audio_dropped.fetch_add(queued - a->target, std::memory_order_relaxed);
            read = write - a->target;
            queued = a->target;
            a->smoothed = queued;
        }
        a->smoothed += (double(queued) - a->smoothed) * 0.02;
        const double error_ms = (a->smoothed - double(a->target)) * 1000.0 / rate;
        const double speed = 1.0 + std::clamp(error_ms * 0.0002, -0.005, 0.005);
        g_stats.audio_ppm.store(int32_t((speed - 1.0) * 1e6), std::memory_order_relaxed);
        double pos = a->phase;
        AVAudioFrameCount i = 0;
        for (; i < frames; ++i) {
            const uint32_t whole = uint32_t(pos);
            if (whole + 1 >= queued) break;
            const float t = float(pos - whole);
            const uint32_t at = (read + whole) % AudioPlayer::kCapacity;
            const uint32_t next = (at + 1) % AudioPlayer::kCapacity;
            float l = a->ring[at * 2] + (a->ring[next * 2] - a->ring[at * 2]) * t;
            float r = a->ring[at * 2 + 1] + (a->ring[next * 2 + 1] - a->ring[at * 2 + 1]) * t;
            if (a->fade) {
                const float g = 1.0f - float(a->fade) / 96.0f;
                l *= g;
                r *= g;
                --a->fade;
            }
            left[i] = l;
            right[i] = r;
            pos += speed;
        }
        if (i < frames) {
            for (AVAudioFrameCount j = i; j < frames; ++j) left[j] = right[j] = 0;
            for (AVAudioFrameCount j = 0; j < std::min<AVAudioFrameCount>(i, 48); ++j) {
                const float g = float(j) / 48.0f;
                left[i - 1 - j] *= g;
                right[i - 1 - j] *= g;
            }
            g_stats.audio_underruns.fetch_add(1, std::memory_order_relaxed);
            g_stats.audio_gap_frames.fetch_add(frames - i, std::memory_order_relaxed);
            a->playing.store(false, std::memory_order_relaxed);
            a->target = std::min(a->target + grow, max_target);
            a->since_dry = 0;
            a->read.store(read + std::min<uint32_t>(uint32_t(pos), queued), std::memory_order_release);
            a->phase = 0;
            return noErr;
        }
        a->since_dry += frames;
        if (a->since_dry >= 10 * uint64_t(rate) && a->target > std::max(min_frames, floor)) {
            a->target = std::max(a->target - shrink, std::max(min_frames, floor));
            a->since_dry = 0;
        }
        const uint32_t used = uint32_t(pos);
        a->phase = pos - used;
        a->read.store(read + used, std::memory_order_release);
        return noErr;
    }];
    [a->engine attachNode:source];
    [a->engine connect:source to:a->engine.mainMixerNode format:format];
    NSError *error = nil;
    if (![a->engine startAndReturnError:&error]) slog(@"no sound (%@)", error.localizedDescription);
}

void stop_audio_player() {
    AudioPlayer *a = g_audio_in;
    if (!a || !a->engine) return;
    [a->engine stop];
    a->engine = nil;
    dispatch_sync(a->queue, ^{
        a->write = 0;
        a->read = 0;
        a->playing = false;
        a->target = 0;
        a->started = false;
        a->floor = 0;
        a->late_now = a->late_before = 0;
        a->late_window = 0;
        a->last_sequence = 0;
    });
}

void reset_audio_decoder() {
    dispatch_sync(g_audio_in->queue, ^{
        if (g_audio_in->decoder) {
            AudioConverterDispose(g_audio_in->decoder);
            g_audio_in->decoder = nullptr;
        }
        g_audio_in->cookie.clear();
    });
}

// MARK: Guest: controller

dispatch_source_t g_pad_timer;
std::atomic<void *> g_view_touch{nullptr};  // the viewer's on-screen controls
uint8_t g_pad_history[kPadHistory][12];
uint32_t g_pad_sequence = 0;
std::atomic<uint64_t> g_keys[4];  // HID usage codes held, from the viewer's key presses

void key_set(int code, bool down) {
    if (code < 0 || code > 255) return;
    const uint64_t bit = uint64_t(1) << (code & 63);
    if (down) g_keys[code >> 6].fetch_or(bit, std::memory_order_relaxed);
    else g_keys[code >> 6].fetch_and(~bit, std::memory_order_relaxed);
}

bool key_held(int code) { return code >= 0 && code < 256 && (g_keys[code >> 6].load(std::memory_order_relaxed) >> (code & 63) & 1); }

// The keyboard as a controller: WASD or the arrows are the left stick, Space or K is A, L or Backspace B, J X,
// I Y, Q and E the shoulders, Z and C the triggers, Return Start (Menu), Tab Back (Options). HID usage codes.
bool read_keyboard(uint8_t state[12]) {
    auto any = [](std::initializer_list<int> codes) {
        for (int c : codes) if (key_held(c)) return true;
        return false;
    };
    uint16_t buttons = 0;
    if (any({0x2C, 0x0E})) buttons |= kA;              // Space, K
    if (any({0x0F, 0x2A})) buttons |= kB;              // L, Backspace
    if (any({0x0D})) buttons |= kX;                    // J
    if (any({0x0C})) buttons |= kY;                    // I
    if (any({0x14})) buttons |= kLB;                   // Q
    if (any({0x08})) buttons |= kRB;                   // E
    if (any({0x28, 0x58})) buttons |= kMenu;           // Return, keypad Enter
    if (any({0x2B})) buttons |= kOptions;              // Tab
    const bool left = any({0x04, 0x50}), right = any({0x07, 0x4F}), up = any({0x1A, 0x52}), down = any({0x16, 0x51});
    const int16_t lx = int16_t((right ? 32767 : 0) - (left ? 32767 : 0));
    const int16_t ly = int16_t((up ? 32767 : 0) - (down ? 32767 : 0));
    const uint8_t lt = any({0x1D}) ? 255 : 0, rt = any({0x06}) ? 255 : 0;  // Z, C
    if (!buttons && !lx && !ly && !lt && !rt) return false;
    std::memcpy(state, &buttons, 2);
    state[2] = lt;
    state[3] = rt;
    std::memcpy(state + 4, &lx, 2);
    std::memcpy(state + 6, &ly, 2);
    return true;
}

bool read_touch(uint8_t state[12]);

// A real controller on the guest (Helix's own process may use GameController freely).
bool read_controller(uint8_t state[12]) {
    Class gc = NSClassFromString(@"GCController");
    if (!gc) return false;
    id controller = msg(gc, "current");
    id pad = msg(controller, "extendedGamepad");
    if (!pad) {
        for (id c in (NSArray *)msg(gc, "controllers")) {
            if ((pad = msg(c, "extendedGamepad"))) break;
        }
    }
    if (!pad) return false;
    auto pressed = [&](const char *name) {
        id b = msg(pad, name);
        return b && ((BOOL (*)(id, SEL))objc_msgSend)(b, sel_registerName("isPressed"));
    };
    auto value = [&](id element) { return element ? ((float (*)(id, SEL))objc_msgSend)(element, sel_registerName("value")) : 0.0f; };
    auto axis = [&](const char *stick, const char *which) { return value(msg(msg(pad, stick), which)); };
    id dpad = msg(pad, "dpad");
    auto dpad_pressed = [&](const char *name) {
        id b = msg(dpad, name);
        return b && ((BOOL (*)(id, SEL))objc_msgSend)(b, sel_registerName("isPressed"));
    };
    uint16_t buttons = 0;
    if (dpad_pressed("up")) buttons |= kUp;
    if (dpad_pressed("down")) buttons |= kDown;
    if (dpad_pressed("left")) buttons |= kLeft;
    if (dpad_pressed("right")) buttons |= kRight;
    if (pressed("buttonMenu")) buttons |= kMenu;
    if (pressed("buttonOptions")) buttons |= kOptions;
    if (pressed("leftThumbstickButton")) buttons |= kL3;
    if (pressed("rightThumbstickButton")) buttons |= kR3;
    if (pressed("leftShoulder")) buttons |= kLB;
    if (pressed("rightShoulder")) buttons |= kRB;
    if (pressed("buttonA")) buttons |= kA;
    if (pressed("buttonB")) buttons |= kB;
    if (pressed("buttonX")) buttons |= kX;
    if (pressed("buttonY")) buttons |= kY;
    auto s16 = [](float v) { return int16_t(std::clamp(v, -1.0f, 1.0f) * 32767.0f); };
    auto u8 = [](float v) { return uint8_t(std::clamp(v, 0.0f, 1.0f) * 255.0f + 0.5f); };
    const int16_t sticks[4] = {s16(axis("leftThumbstick", "xAxis")), s16(axis("leftThumbstick", "yAxis")),
                               s16(axis("rightThumbstick", "xAxis")), s16(axis("rightThumbstick", "yAxis"))};
    std::memcpy(state, &buttons, 2);
    state[2] = u8(value(msg(pad, "leftTrigger")));
    state[3] = u8(value(msg(pad, "rightTrigger")));
    std::memcpy(state + 4, sticks, 8);
    return true;
}

void read_pad(uint8_t state[12]) {
    std::memset(state, 0, 12);
    if (read_controller(state)) return;
    if (read_keyboard(state)) return;
    read_touch(state);
}

void send_pad() {
    std::memmove(g_pad_history[1], g_pad_history[0], sizeof(g_pad_history[0]) * (kPadHistory - 1));
    read_pad(g_pad_history[0]);
    ++g_pad_sequence;
    const int count = int(std::min<uint32_t>(g_pad_sequence, kPadHistory));
    uint8_t packet[8 + kPadHistory * 12];
    packet[0] = kPad;
    packet[1] = uint8_t(count);
    packet[2] = packet[3] = 0;
    std::memcpy(packet + 4, &g_pad_sequence, 4);
    std::memcpy(packet + 8, g_pad_history, size_t(count) * 12);
    HelixPlaySendData(0, packet, 8 + size_t(count) * 12);
}

void start_pad_sender() {
    if (g_pad_timer) return;
    g_pad_sequence = 0;
    std::memset(g_pad_history, 0, sizeof g_pad_history);
    g_pad_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                         dispatch_queue_create("com.E5N97.helix.stream.pad", DISPATCH_QUEUE_SERIAL));
    dispatch_source_set_timer(g_pad_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 120, NSEC_PER_SEC / 1000);
    dispatch_source_set_event_handler(g_pad_timer, ^{ send_pad(); });
    dispatch_resume(g_pad_timer);
}

void stop_pad_sender() {
    if (g_pad_timer) {
        dispatch_source_cancel(g_pad_timer);
        g_pad_timer = nil;
    }
}

}  // namespace

// MARK: - Guest: the viewer screen

/// On-screen controls for a guest with no controller or keyboard: a stick on the left half, A B X Y on the
/// right, Start top right. Hidden as soon as a controller or keyboard is used.
@interface HPSTouchPad : UIView
@property(nonatomic) BOOL active;
- (void)readState:(uint8_t *)state;
@end

@implementation HPSTouchPad {
    os_unfair_lock _lock;
    uint16_t _buttons;
    float _x, _y;
    UITouch *_stickTouch;
    CGPoint _stickOrigin;
    NSMapTable<UITouch *, NSNumber *> *_buttonTouches;
    NSArray<UIView *> *_buttonViews;
    UIView *_stickBase, *_stickKnob;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.multipleTouchEnabled = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _lock = OS_UNFAIR_LOCK_INIT;
        _buttonTouches = [NSMapTable strongToStrongObjectsMapTable];
        _active = YES;
        NSArray *labels = @[ @"A", @"B", @"X", @"Y", @"☰" ];
        NSMutableArray *views = [NSMutableArray array];
        for (NSString *label in labels) {
            UILabel *v = [UILabel new];
            v.text = label;
            v.textAlignment = NSTextAlignmentCenter;
            v.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
            v.textColor = [UIColor colorWithWhite:1 alpha:0.9];
            v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
            v.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
            v.layer.borderWidth = 1.5;
            v.clipsToBounds = YES;
            [self addSubview:v];
            [views addObject:v];
        }
        _buttonViews = views;
        _stickBase = [UIView new];
        _stickBase.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        _stickBase.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
        _stickBase.layer.borderWidth = 1.5;
        _stickBase.hidden = YES;
        _stickKnob = [UIView new];
        _stickKnob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.4];
        _stickKnob.hidden = YES;
        [self addSubview:_stickBase];
        [self addSubview:_stickKnob];
    }
    return self;
}

- (void)setActive:(BOOL)active {
    _active = active;
    for (UIView *v in _buttonViews) v.hidden = !active;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    const CGFloat size = 62, gap = 10;
    const UIEdgeInsets safe = self.safeAreaInsets;
    const CGFloat right = self.bounds.size.width - safe.right - 24, bottom = self.bounds.size.height - safe.bottom - 24;
    const CGFloat cx = right - size * 1.5 - gap, cy = bottom - size * 1.5 - gap;
    // A bottom, B right, X left, Y top: the Xbox diamond.
    const CGPoint centres[4] = {{cx, cy + size + gap}, {cx + size + gap, cy}, {cx - size - gap, cy}, {cx, cy - size - gap}};
    for (int i = 0; i < 4; ++i) {
        _buttonViews[i].frame = CGRectMake(centres[i].x - size / 2, centres[i].y - size / 2, size, size);
        _buttonViews[i].layer.cornerRadius = size / 2;
    }
    _buttonViews[4].frame = CGRectMake(right - 56, safe.top + 20, 56, 40);
    _buttonViews[4].layer.cornerRadius = 12;
    _stickBase.layer.cornerRadius = 60;
    _stickKnob.layer.cornerRadius = 26;
}

- (int)buttonAt:(CGPoint)p {
    for (int i = 0; i < 5; ++i)
        if (CGRectContainsPoint(CGRectInset(_buttonViews[i].frame, -10, -10), p)) return i;
    return -1;
}

static const uint16_t kButtonMasks[5] = {0x1000, 0x2000, 0x4000, 0x8000, 0x0010};

- (void)recompute {
    uint16_t buttons = 0;
    for (UITouch *t in _buttonTouches) buttons |= kButtonMasks[[_buttonTouches objectForKey:t].intValue];
    os_unfair_lock_lock(&_lock);
    _buttons = buttons;
    os_unfair_lock_unlock(&_lock);
    for (int i = 0; i < 5; ++i) _buttonViews[i].backgroundColor = [UIColor colorWithWhite:1 alpha:(buttons & kButtonMasks[i]) ? 0.4 : 0.14];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_active) { [super touchesBegan:touches withEvent:event]; return; }
    for (UITouch *t in touches) {
        const CGPoint p = [t locationInView:self];
        const int b = [self buttonAt:p];
        if (b >= 0) {
            [_buttonTouches setObject:@(b) forKey:t];
        } else if (!_stickTouch && p.x < self.bounds.size.width / 2) {
            _stickTouch = t;
            _stickOrigin = p;
            _stickBase.frame = CGRectMake(p.x - 60, p.y - 60, 120, 120);
            _stickKnob.frame = CGRectMake(p.x - 26, p.y - 26, 52, 52);
            _stickBase.hidden = _stickKnob.hidden = NO;
        }
    }
    [self recompute];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        if (t == _stickTouch) {
            const CGPoint p = [t locationInView:self];
            CGFloat dx = p.x - _stickOrigin.x, dy = p.y - _stickOrigin.y;
            const CGFloat length = hypot(dx, dy), limit = 60;
            if (length > limit) { dx *= limit / length; dy *= limit / length; }
            _stickKnob.center = CGPointMake(_stickOrigin.x + dx, _stickOrigin.y + dy);
            os_unfair_lock_lock(&_lock);
            _x = dx / limit;
            _y = -dy / limit;
            os_unfair_lock_unlock(&_lock);
        } else if ([_buttonTouches objectForKey:t]) {
            const int b = [self buttonAt:[t locationInView:self]];
            if (b >= 0) [_buttonTouches setObject:@(b) forKey:t];  // slide between buttons
        }
    }
    [self recompute];
}

- (void)endTouches:(NSSet<UITouch *> *)touches {
    for (UITouch *t in touches) {
        if (t == _stickTouch) {
            _stickTouch = nil;
            _stickBase.hidden = _stickKnob.hidden = YES;
            os_unfair_lock_lock(&_lock);
            _x = _y = 0;
            os_unfair_lock_unlock(&_lock);
        }
        [_buttonTouches removeObjectForKey:t];
    }
    [self recompute];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self endTouches:touches]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self endTouches:touches]; }

- (void)readState:(uint8_t *)state {
    os_unfair_lock_lock(&_lock);
    const uint16_t buttons = _buttons;
    const int16_t lx = int16_t(std::clamp(_x, -1.0f, 1.0f) * 32767), ly = int16_t(std::clamp(_y, -1.0f, 1.0f) * 32767);
    os_unfair_lock_unlock(&_lock);
    std::memcpy(state, &buttons, 2);
    std::memcpy(state + 4, &lx, 2);
    std::memcpy(state + 6, &ly, 2);
}
@end

namespace {
bool read_touch(uint8_t state[12]) {
    HPSTouchPad *touch = (__bridge HPSTouchPad *)g_view_touch.load();
    if (!touch || !touch.active) return false;
    [touch readState:state];
    return true;
}
}  // namespace

@interface HPSView : UIView
@end
@implementation HPSView
+ (Class)layerClass { return AVSampleBufferDisplayLayer.class; }
@end

@interface HPSViewController : UIViewController <UIGestureRecognizerDelegate>
@property(nonatomic, strong) HPSTouchPad *touch;
@property(nonatomic, strong) UISegmentedControl *fit;
@property(nonatomic, strong) UILabel *status;
@property(nonatomic, strong) UIButton *leave;
@end

@implementation HPSViewController
static NSString *const kViewerFit = @"helix.playTogether.viewerFit";

- (void)loadView {
    HPSView *view = [HPSView new];
    view.backgroundColor = UIColor.blackColor;
    self.view = view;
    self.touch = [[HPSTouchPad alloc] initWithFrame:view.bounds];
    [view addSubview:self.touch];
    g_view_touch = (__bridge void *)self.touch;

    self.fit = [[UISegmentedControl alloc] initWithItems:@[ @"Fit", @"Fill", @"Stretch" ]];
    self.fit.selectedSegmentIndex = [NSUserDefaults.standardUserDefaults integerForKey:kViewerFit];
    [self.fit addTarget:self action:@selector(fitChanged) forControlEvents:UIControlEventValueChanged];
    self.fit.translatesAutoresizingMaskIntoConstraints = NO;
    self.fit.alpha = 0;
    [view addSubview:self.fit];

    self.leave = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration grayButtonConfiguration];
    config.title = @"Leave";
    config.image = [UIImage systemImageNamed:@"xmark"];
    config.imagePadding = 6;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseForegroundColor = UIColor.whiteColor;
    config.baseBackgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    self.leave.configuration = config;
    [self.leave addTarget:self action:@selector(leaveTapped) forControlEvents:UIControlEventTouchUpInside];
    self.leave.translatesAutoresizingMaskIntoConstraints = NO;
    self.leave.alpha = 0;
    [view addSubview:self.leave];

    self.status = [UILabel new];
    self.status.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.status.textColor = UIColor.whiteColor;
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.numberOfLines = 0;
    self.status.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:self.status];

    [NSLayoutConstraint activateConstraints:@[
        [self.fit.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [self.fit.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:12],
        [self.leave.leadingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [self.leave.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:12],
        [self.status.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [self.status.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [self.status.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor multiplier:0.8],
    ]];
    [self applyFit];
    // Two fingers show the picture choice and Leave for a few seconds (one finger is the controls').
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showChrome)];
    tap.numberOfTouchesRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    tap.delegate = self;
    [view addGestureRecognizer:tap];
    // Pinch out fills the screen, pinch in fits the whole picture (and shows the choice).
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
    pinch.cancelsTouchesInView = NO;
    pinch.delaysTouchesEnded = NO;
    pinch.delegate = self;
    [view addGestureRecognizer:pinch];
    // Two fingers held for half a second also show it.
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.numberOfTouchesRequired = 2;
    hold.minimumPressDuration = 0.5;
    hold.cancelsTouchesInView = NO;
    hold.delaysTouchesEnded = NO;
    hold.delegate = self;
    [view addGestureRecognizer:hold];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)pinched:(UIPinchGestureRecognizer *)pinch {
    if (pinch.state != UIGestureRecognizerStateEnded) return;
    const NSInteger choice = pinch.scale > 1.15 ? 1 : pinch.scale < 0.87 ? 0 : -1;
    if (choice < 0) { [self showChrome]; return; }
    self.fit.selectedSegmentIndex = choice;
    [self fitChanged];
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) [self showChrome];
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)usedKeyboardOrController {
    if (self.touch.active) self.touch.active = NO;
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    bool ours = false;
    for (UIPress *p in presses)
        if (p.key) {
            key_set(int(p.key.keyCode), true);
            ours = true;
        }
    if (ours) [self usedKeyboardOrController];
    else [super pressesBegan:presses withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *p in presses) if (p.key) key_set(int(p.key.keyCode), false);
    [super pressesEnded:presses withEvent:event];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *p in presses) if (p.key) key_set(int(p.key.keyCode), false);
    [super pressesCancelled:presses withEvent:event];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
    [self showChrome];
    // A controller connected: the on-screen controls step aside.
    Class gc = NSClassFromString(@"GCController");
    if (gc && [(NSArray *)msg(gc, "controllers") count]) self.touch.active = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(usedKeyboardOrController)
                                               name:gc_constant("GCControllerDidConnectNotification") object:nil];
}

- (void)applyFit {
    NSArray *gravities = @[ AVLayerVideoGravityResizeAspect, AVLayerVideoGravityResizeAspectFill, AVLayerVideoGravityResize ];
    const NSInteger i = std::clamp<NSInteger>(self.fit.selectedSegmentIndex, 0, 2);
    ((AVSampleBufferDisplayLayer *)self.view.layer).videoGravity = gravities[i];
}
- (void)fitChanged {
    [NSUserDefaults.standardUserDefaults setInteger:self.fit.selectedSegmentIndex forKey:kViewerFit];
    [self applyFit];
    [self showChrome];
}
- (void)showChrome {
    [UIView animateWithDuration:0.2 animations:^{ self.fit.alpha = 1; self.leave.alpha = 1; }];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideChrome) object:nil];
    [self performSelector:@selector(hideChrome) withObject:nil afterDelay:4];
}
- (void)hideChrome {
    [UIView animateWithDuration:0.3 animations:^{ self.fit.alpha = 0; self.leave.alpha = 0; }];
}
- (void)cycleFit {
    self.fit.selectedSegmentIndex = (std::clamp<NSInteger>(self.fit.selectedSegmentIndex, 0, 2) + 1) % 3;
    [self fitChanged];
}
- (void)leaveTapped {
    HelixPlayLeave();
    viewer_close();
}
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }
@end

namespace {

UIWindow *g_viewer_window;

UIWindowScene *active_scene() {
    UIWindowScene *fallback = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
        fallback = (UIWindowScene *)s;
    }
    return fallback;
}

void viewer_status(NSString *text) {
    HPSViewController *c = (HPSViewController *)g_viewer_window.rootViewController;
    if (![c isKindOfClass:HPSViewController.class]) return;
    c.status.text = text;
    c.status.hidden = text == nil;
}

void viewer_open() {
    if (g_viewer_window) return;
    slog(@"viewer opened");
    UIWindowScene *s = active_scene();
    g_viewer_window = s ? [[UIWindow alloc] initWithWindowScene:s] : [[UIWindow alloc] init];
    g_viewer_window.windowLevel = UIWindowLevelNormal + 2;  // over Helix
    HPSViewController *controller = [HPSViewController new];
    g_viewer_window.rootViewController = controller;
    [g_viewer_window makeKeyAndVisible];
    // The Helix bar, as in a game: picture choice, keep awake, sound, Play Together and leave.
    __weak HPSViewController *weak = controller;
    HelixGameBarStartOnViewer(g_viewer_window, ^{ [weak cycleFit]; }, ^{ [weak leaveTapped]; });
    dispatch_sync(g_view.video_queue, ^{
        g_view.layer = (AVSampleBufferDisplayLayer *)controller.view.layer;
        g_view.frames.clear();
        g_view.waiting_key = true;
        g_view.any_picture = false;
        g_view.key_requested = 0;
        g_view.last_captured = 0;
        g_view.last_shown_at = 0;
        g_view.report_at = now_seconds() + 1;
    });
    start_audio_player();
    start_pad_sender();
    viewer_status(@"Waiting for the host's picture…");
    g_viewer_up = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        __block bool any = true;
        if (g_viewer_up.load()) dispatch_sync(g_view.video_queue, ^{ any = g_view.any_picture; });
        if (!any) {
            slog(@"no picture from the host after 8 s");
            viewer_status(@"Connected, but the host isn't sending a picture.\nOn the host, check \"Stream to guests\" is on for this game, then open it again.");
        }
    });
    UIApplication.sharedApplication.idleTimerDisabled = YES;
}

void viewer_close() {
    if (!g_viewer_window) return;
    g_viewer_up = false;
    stop_pad_sender();
    stop_audio_player();
    reset_audio_decoder();
    dispatch_sync(g_view.video_queue, ^{
        [g_view.layer.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
        g_view.layer = nil;
        g_view.frames.clear();
        if (g_view.format) {
            CFRelease(g_view.format);
            g_view.format = nullptr;
        }
    });
    for (auto &k : g_keys) k = 0;
    g_view_touch = nullptr;
    HelixGameBarStopOnViewer();
    g_viewer_window.hidden = YES;
    g_viewer_window.rootViewController = nil;
    g_viewer_window = nil;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    slog(@"viewer closed");
}

// MARK: - Callbacks (Helix's game queue)

bool i_am_viewer() { return HelixPlayTogetherInHelix() && !g_host_ready.load(); }

void on_started(HelixPlayRole role, int player, void *) {
    g_player = player;
    g_role = role;
    if (role == HelixPlayRoleGuest && i_am_viewer()) {
        NSString *mode = HelixPlayTogetherHostMode();
        if ([mode isEqualToString:@"stream"]) {
            slog(@"joined a stream as player %d", player + 1);
            dispatch_async(dispatch_get_main_queue(), ^{ viewer_open(); });
        }
    } else if (role == HelixPlayRoleHost && !g_host_ready.load() && !HelixPlayTogetherInHelix()) {
        // A stream game whose hooks didn't go in at launch: late is better than never (the picture still works;
        // sound only if the game queues it after this).
        HelixPlayStreamGameWillStart();
        if (g_host_ready.load()) {
            slog(@"hooks went in late (at hosting); hosting a stream (%d players)", g_players.load());
            start_pad_watch();
        }
    } else if (role == HelixPlayRoleHost && g_host_ready.load()) {
        slog(@"hosting a stream (%d players)", g_players.load());
        start_pad_watch();
    }
}

void on_joined(int player, const char *, void *) {
    if (g_role.load() != HelixPlayRoleHost || !g_host_ready.load() || player < 1) return;
    g_guests.fetch_add(1);
    send_hello(player);
    for (double delay : {0.3, 2.0, 5.5})
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(delay * NSEC_PER_SEC)), g_video.queue, ^{ bitrate_from_round_trip(player); });
}

void on_left(int player, void *) {
    if (g_role.load() == HelixPlayRoleHost && g_host_ready.load() && player >= 1) {
        if (player <= 3) drop_controller(player);
        if (g_guests.fetch_sub(1) <= 1) {
            g_guests = 0;
            g_audio_source = 0;
        }
    }
}

void on_control(int from, const void *bytes, size_t length, void *) {
    const uint8_t *p = static_cast<const uint8_t *>(bytes);
    if (length < 1) return;
    const int role = g_role.load();
    switch (p[0]) {
        case kHello: {
            if (role != HelixPlayRoleGuest || length < 6 || !g_viewer_up.load()) return;
            const uint32_t protocol = get<uint32_t>(p + 1);
            if (protocol != kProtocol) {
                slog(@"host's stream protocol %u, this Helix's %u", protocol, kProtocol);
                dispatch_async(dispatch_get_main_queue(), ^{
                    viewer_status(@"The host's Helix streams differently. Update Helix on both devices to play together.");
                });
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    HelixPlayLeave();
                    viewer_close();
                });
            }
            break;
        }
        case kAudioCookie:
            if (role == HelixPlayRoleGuest && i_am_viewer()) audio_cookie(p + 1, length - 1);
            break;
        case kKeyRequest:
            if (role == HelixPlayRoleHost && g_host_ready.load()) {
                g_video.force_key = true;
                g_stats.key_requests.fetch_add(1, std::memory_order_relaxed);
            }
            break;
        case kLossReport:
            if (role == HelixPlayRoleHost && g_host_ready.load() && length >= 9) loss_report(from, p, length);
            break;
        case kSlot:
            if (role == HelixPlayRoleGuest && length >= 2) slog(@"driving controller %d on the host", p[1] + 1);
            break;
        case kPause:
            if (role == HelixPlayRoleGuest && length >= 2 && g_viewer_up.load()) {
                const bool paused = p[1];
                dispatch_async(dispatch_get_main_queue(), ^{ viewer_status(paused ? @"The host paused the stream" : nil); });
            }
            break;
    }
}

void on_data(int from, const void *bytes, size_t length, void *) {
    const uint8_t *p = static_cast<const uint8_t *>(bytes);
    if (length < 1) return;
    switch (p[0]) {
        case kPad:
            if (g_role.load() == HelixPlayRoleHost && g_host_ready.load()) pad_received(from, p, length);
            break;
        case kVideo: {
            if (g_role.load() != HelixPlayRoleGuest || !g_viewer_up.load()) return;
            NSData *copy = [NSData dataWithBytes:bytes length:length];
            dispatch_async(g_view.video_queue, ^{
                if (g_view.layer) video_fragment(static_cast<const uint8_t *>(copy.bytes), copy.length);
            });
            break;
        }
        case kAudio:
            if (g_role.load() == HelixPlayRoleGuest && g_viewer_up.load()) audio_packet(p, length);
            break;
    }
}

void on_ended(HelixPlayEndReason reason, void *) {
    const bool was_host = g_role.load() == HelixPlayRoleHost;
    g_role = 0;
    g_player = -1;
    g_guests = 0;
    g_audio_source = 0;
    if (was_host)
        for (int i = 1; i < 4; ++i) drop_controller(i);
    slog(@"ended (%d)", int(reason));
    if (g_viewer_up.load()) {
        NSString *text = reason == HelixPlayEndedHostLeft ? @"The host ended Play Together"
                       : reason == HelixPlayEndedLostConnection ? @"Lost the connection to the host"
                       : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!text) { viewer_close(); return; }
            viewer_status(text);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ viewer_close(); });
        });
    }
}

// Every 5 s during a session: what went through, into the Play Together log.
void start_stats() {
    g_stats_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                           dispatch_queue_create("com.E5N97.helix.stream.stats", DISPATCH_QUEUE_SERIAL));
    dispatch_source_set_timer(g_stats_timer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(g_stats_timer, ^{
        Stats &t = g_stats;
        auto take = [](std::atomic<uint32_t> &v) { return v.exchange(0, std::memory_order_relaxed); };
        const int role = g_role.load();
        if (role == HelixPlayRoleHost && g_host_ready.load() && g_guests.load() > 0) {
            const int delay = t.picture_delay_ms.exchange(-1);
            slog(@"host 5 s: %u frames (%u full), %.1f Mbps, %u sound packets, %u controller packets, round trip %d ms, "
                 @"picture delay %@",
                 take(t.frames), take(t.keys), g_video.bitrate.load() / 1e6, take(t.audio_packets), take(t.pads), HelixPlayRoundTrip(1),
                 delay >= 0 ? [NSString stringWithFormat:@"%d ms (capture to the guest's screen)", delay] : @"not measured yet");
        } else if (g_viewer_up.load()) {
            slog(@"guest 5 s: %u video packets, %u frames shown, %u lost, %u full frames asked for; %u sound packets, %u out of "
                 @"order, %u lost, %u trimmed; ran dry %u times; buffer %u ms (aiming %u), speed %+d ppm; round trip %d ms",
                 take(t.video_packets), take(t.frames), take(t.frames_lost), take(t.key_requests), take(t.audio_packets), take(t.audio_late),
                 take(t.audio_lost), take(t.audio_dropped), take(t.audio_underruns), t.buffer_ms.load(), t.audio_target_ms.load(),
                 int(t.audio_ppm.load()), HelixPlayRoundTrip(0));
            take(t.audio_gap_frames);
        } else {
            for (auto *v : {&t.video_packets, &t.frames, &t.frames_lost, &t.key_requests, &t.keys, &t.audio_packets, &t.audio_late,
                            &t.audio_lost, &t.audio_dropped, &t.pads, &t.audio_underruns, &t.audio_gap_frames})
                take(*v);
        }
    });
    dispatch_resume(g_stats_timer);
}

}  // namespace

// MARK: - Helix's entry points

void HelixPlayStreamAttach(void) {
    // A flag, not dispatch_once: registering asks for HelixPlayTogether.shared, which calls back in here.
    static std::atomic<bool> attached{false};
    if (attached.exchange(true)) return;
    {
        g_video.queue = dispatch_queue_create("com.E5N97.helix.stream.video-out", DISPATCH_QUEUE_SERIAL);
        g_audio_out.queue = dispatch_queue_create("com.E5N97.helix.stream.audio-out", DISPATCH_QUEUE_SERIAL);
        g_view.video_queue = dispatch_queue_create("com.E5N97.helix.stream.video-in", DISPATCH_QUEUE_SERIAL);
        g_audio_in = new AudioPlayer;
        g_audio_in->queue = dispatch_queue_create("com.E5N97.helix.stream.audio-in", DISPATCH_QUEUE_SERIAL);
        start_stats();
        static const HelixPlayCallbacks callbacks = {on_started, on_joined, on_left, on_control, on_data, on_ended};
        HelixPlayRegisterStream(&callbacks, nullptr);
    }
}

void HelixPlayStreamGameWillStart(void) {
    NSDictionary *declared = HelixPlayTogetherDeclaration();
    if (![declared isKindOfClass:NSDictionary.class] || ![declared[@"mode"] isEqual:@"stream"]) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const NSInteger players = [declared[@"players"] integerValue];
        g_players = int(std::clamp<NSInteger>(players ?: 2, 2, 4));
        install_picture_hooks();
        install_sound_hooks();
        g_host_ready = true;
        HelixPlayStreamAttach();
        HelixPlayTogetherLog(@"stream: %@ streams to guests (%d players); picture and sound hooks in",
                             [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"this game", g_players.load());
    });
}

BOOL HelixPlayStreamViewerShowing(void) { return g_viewer_up.load(); }

// MARK: - Level 1: the game's own calls

int HelixPlaySubmitVideo(void *commandBuffer, void *texture) {
    if (!g_host_ready.load() || !commandBuffer || !texture) return -1;
    g_manual_video = true;
    picture_tap((__bridge id<MTLCommandBuffer>)commandBuffer, (__bridge id<MTLTexture>)texture);
    return 0;
}

int HelixPlaySubmitAudio(const float *samples, int frames, int channels, int sampleRate) {
    if (!g_host_ready.load() || !samples || frames <= 0 || channels <= 0 || sampleRate < 8000) return -1;
    g_manual_audio = true;
    static thread_local std::vector<float> stereo;
    stereo.resize(size_t(frames) * 2);
    for (int i = 0; i < frames; ++i) {
        stereo[i * 2] = samples[size_t(i) * channels];
        stereo[i * 2 + 1] = channels > 1 ? samples[size_t(i) * channels + 1] : stereo[i * 2];
    }
    sound_tap(1, stereo.data(), uint32_t(frames), sampleRate);
    return 0;
}

int HelixPlayStreamStart(const HelixPlayStreamOptions *options) {
    if (!g_host_ready.load()) return -1;
    if (g_paused.exchange(false)) {
        const uint8_t pause[2] = {kPause, 0};
        HelixPlaySendControl(HELIX_PLAY_EVERYONE, pause, 2);
        g_video.force_key = true;
    }
    (void)options;
    return 0;
}

void HelixPlayStreamStop(void) {
    if (!g_host_ready.load() || g_paused.exchange(true)) return;
    const uint8_t pause[2] = {kPause, 1};
    HelixPlaySendControl(HELIX_PLAY_EVERYONE, pause, 2);
}

int HelixPlayStreamControllerPlayer(const void *controller) {
    if (!controller) return -1;
    std::lock_guard<std::mutex> lock(g_pads_mutex);
    for (int i = 1; i < 4; ++i)
        if ((__bridge void *)g_pads[i].controller == controller) return i;
    return -1;
}

void HelixPlaySetDropPolicy(int policy) { g_drop_policy = policy; }
