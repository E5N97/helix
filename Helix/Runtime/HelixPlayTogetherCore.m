//
//  HelixPlayTogetherCore.m
//  Helix
//
//  Play Together: presence, discovery, sessions and the game API (HelixPlayTogether.h).
//
//  Discovery: each Helix with Play Together on runs a TCP listener (port 47823 when free) advertised as
//  `_helixplay._tcp` with a TXT record (name, game, hosting, versions), and browses for the others,
//  peer-to-peer Wi-Fi included. Over Tailscale there's no Bonjour, so Helix asks addresses it has joined
//  before for their presence directly, and a player can type a Tailscale name or 100.x address.
//
//  A session: the host's TCP listener takes join requests. A guest says hello (Play Together protocol and
//  Helix version, name, game); the host checks the versions match and asks its player to Accept or Decline.
//  On Accept the guest gets its player number, a token and the host's UDP port, and opens the UDP data
//  channel. TCP carries Helix's own messages (JSON) and the game's control bytes; UDP carries pings and the
//  game's data. The host relays between guests.
//
//  Frames on TCP: [kind:1][length:4, big-endian][payload]. Datagrams: [kind:1][token:4][payload].
//  All networking runs on one serial queue; what the UI reads is published to the main queue.
//

#import "HelixPlayTogetherCore.h"
#import "HelixPlayTogether.h"
#import "../../LiveContainer/utils.h"
#import "../../LiveContainer/LCSharedUtils.h"
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#import <Network/Network.h>
#import <os/lock.h>
#include <stdatomic.h>
#import <UIKit/UIKit.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>

extern NSUserDefaults *lcUserDefaults;
extern NSUserDefaults *lcSharedDefaults;

NSNotificationName const HelixPlayTogetherChanged = @"HelixPlayTogetherChanged";
NSNotificationName const HelixPlayTogetherRequest = @"HelixPlayTogetherRequest";
NSNotificationName const HelixPlayTogetherMessage = @"HelixPlayTogetherMessage";
NSNotificationName const HelixPlayTogetherFollow = @"HelixPlayTogetherFollow";
NSNotificationName const HelixPlayTogetherPlayerLeft = @"HelixPlayTogetherPlayerLeft";
NSNotificationName const HelixPlayTogetherHostGone = @"HelixPlayTogetherHostGone";
NSNotificationName const HelixPlayTogetherVersionMismatch = @"HelixPlayTogetherVersionMismatch";

NSString *HelixPlayVersionMessage(NSString *name, NSString *theirs, NSString *mine) {
    return [NSString stringWithFormat:@"%@ is on Helix %@ and you're on Helix %@. Please make sure you're both on the same version and build to play together.", name.length ? name : @"The other player", theirs.length ? theirs : @"an older version", mine];
}
static NSString *const HPTLastHostKey = @"helix.ptLastHost";   // device ID of the last host joined (not mirrored)
NSString *const HelixPlayEnabledKey = @"helix.playTogether.enabled";
NSString *const HelixPlayStreamTestKey = @"helix.playTogether.streamTest";
NSString *const HelixPlayNameKey = @"helix.playTogether.name";
NSString *const HelixPlayLaunchKey = @"helix.playTogether.launch";
static NSString *const HelixPlayDeviceKey = @"helix.playTogether.deviceID";
static NSString *const HelixPlayRecentKey = @"helix.playTogether.tailscaleHosts";
const uint16_t HelixPlayPort = 47823;
const NSInteger HelixPlayProtocol = 1;

static const char *HPTService = "_helixplay._tcp";

enum { HPTFrameHelix = 1, HPTFrameGame = 2 };
enum { HPTDatagramHello = 1, HPTDatagramHelloAck = 2, HPTDatagramPing = 3, HPTDatagramPong = 4, HPTDatagramGame = 5 };
static const uint8_t HPTEveryone = 0xFF;

// MARK: - Preferences

static NSUserDefaults *HPTMine(void) { return lcUserDefaults ?: NSUserDefaults.standardUserDefaults; }

/// Helix's own setting, or the copy in the app group (a game in a Helix window runs in the helper process).
static id HPTPref(NSString *key) { return [HPTMine() objectForKey:key] ?: [lcSharedDefaults objectForKey:key]; }

/// Tailscale addresses joined before, from Helix and from games: each keeps its own settings, so a name typed in
/// a game's Helix bar would otherwise never be looked for from Helix's Library (and the other way round).
static NSArray<NSString *> *HPTRecentHosts(void) {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (id list in @[[HPTMine() objectForKey:@"helix.playTogether.tailscaleHosts"] ?: @[],
                      [lcSharedDefaults objectForKey:@"helix.playTogether.tailscaleHosts"] ?: @[]]) {
        if (![list isKindOfClass:NSArray.class]) continue;
        for (id a in list) if ([a isKindOfClass:NSString.class] && ![all containsObject:a]) [all addObject:a];
    }
    while (all.count > 8) [all removeLastObject];
    return all;
}

static void HPTSetPref(NSString *key, id value) {
    [HPTMine() setObject:value forKey:key];
    [lcSharedDefaults setObject:value forKey:key];
}

// MARK: - Log

/// A running log the player can share from Settings → Play Together (they're often away from a Mac).
/// One file in the app group that every process appends to (Helix, a full-screen game, and a game in a window's
/// helper process), so the game's lines are in the log Helix shares.
static NSString *const HPTLogKey = @"helix.ptlog";   // the old place (Helix's settings), cleared with the log
static NSString *HPTLogWhere = @"Helix";

static dispatch_queue_t HPTLogQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.E5N97.helix.playTogether.log", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static NSString *HPTLogPath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *group = LCSharedUtils.appGroupPath;
        NSURL *dir = group ? [group URLByAppendingPathComponent:@"Library/Caches" isDirectory:YES]
                           : [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        path = [dir URLByAppendingPathComponent:@"Helix Play Together.log"].path;
    });
    return path;
}

// MARK: - A game hosting beside Helix

/// A game in an iPad or Helix window runs in its own process next to Helix, which already has port 47823, so the
/// game listens on another port. Tailscale friends only know 47823 (there's no Bonjour to tell them the port), so
/// the game notes its port here and Helix's listener sends them on to it.
static NSString *HPTGamePortPath(void) {
    return [[HPTLogPath() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Helix Play Together game.plist"];
}

static void HPTNoteGamePort(uint16_t port) {
    if (port) [@{@"port": @(port), @"pid": @(getpid())} writeToFile:HPTGamePortPath() atomically:YES];
    else {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:HPTGamePortPath()];
        if ([d[@"pid"] intValue] == getpid()) [NSFileManager.defaultManager removeItemAtPath:HPTGamePortPath() error:nil];
    }
}

/// The port of a game on this device listening beside Helix, or 0.
static uint16_t HPTGamePort(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:HPTGamePortPath()];
    pid_t pid = [d[@"pid"] intValue];
    // kill(pid, 0) only says whether it's running: EPERM (the sandbox won't let Helix signal the game's
    // helper process) still means it is; ESRCH means it's gone.
    if (pid <= 0 || pid == getpid() || (kill(pid, 0) != 0 && errno == ESRCH)) return 0;
    return (uint16_t)[d[@"port"] intValue];
}

/// "host", "host:1", "[fd7a::1]:1", "fd7a::1" → the same host on `port`.
static NSString *HPTAddressWithPort(NSString *address, uint16_t port) {
    NSString *host = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([host hasPrefix:@"["]) {
        NSRange close = [host rangeOfString:@"]"];
        if (close.location != NSNotFound) host = [host substringWithRange:NSMakeRange(1, close.location - 1)];
        return [NSString stringWithFormat:@"[%@]:%u", host, port];
    }
    NSArray *parts = [host componentsSeparatedByString:@":"];
    if (parts.count > 2) return [NSString stringWithFormat:@"[%@]:%u", host, port];
    return [NSString stringWithFormat:@"%@:%u", parts[0], port];
}

void HelixPlayTogetherLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[Helix] Play Together: %@", text);
    static NSDateFormatter *clock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ clock = [NSDateFormatter new]; clock.dateFormat = @"MM-dd HH:mm:ss.SSS"; });
    NSDate *now = NSDate.date;
    dispatch_async(HPTLogQueue(), ^{
        NSString *line = [NSString stringWithFormat:@"%@ [%@] %@\n", [clock stringFromDate:now], HPTLogWhere, text];
        NSData *bytes = [line dataUsingEncoding:NSUTF8StringEncoding];
        // O_APPEND: whole small lines land intact even when two processes write at once.
        int fd = open(HPTLogPath().fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
        if (fd < 0) return;
        write(fd, bytes.bytes, bytes.length);
        off_t size = lseek(fd, 0, SEEK_END);
        close(fd);
        // Keep it to about the last 200 KB.
        if (size > 400 * 1024) {
            NSData *all = [NSData dataWithContentsOfFile:HPTLogPath()];
            if (all.length > 200 * 1024) {
                NSData *tail = [all subdataWithRange:NSMakeRange(all.length - 200 * 1024, 200 * 1024)];
                NSRange nl = [tail rangeOfData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, tail.length)];
                if (nl.location != NSNotFound) tail = [tail subdataWithRange:NSMakeRange(nl.location + 1, tail.length - nl.location - 1)];
                [tail writeToFile:HPTLogPath() atomically:YES];
            }
        }
    });
}

void HelixPlayTogetherLogLine(NSString *line) { HelixPlayTogetherLog(@"%@", line); }

NSString *HelixPlayTogetherLogText(void) {
    __block NSString *text;
    dispatch_sync(HPTLogQueue(), ^{
        text = [NSString stringWithContentsOfFile:HPTLogPath() encoding:NSUTF8StringEncoding error:nil] ?: @"";
        text = [text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    });
    return text;
}

void HelixPlayTogetherClearLog(void) {
    dispatch_sync(HPTLogQueue(), ^{
        [NSFileManager.defaultManager removeItemAtPath:HPTLogPath() error:nil];
        [HPTMine() removeObjectForKey:HPTLogKey];
    });
}

static NSString *HPTErr(nw_error_t error) {
    return error ? [NSString stringWithFormat:@"error %d", nw_error_get_error_code(error)] : @"no error";
}

static NSString *HPTDeviceID(void) {
    NSString *id_ = HPTPref(HelixPlayDeviceKey);
    if (![id_ isKindOfClass:NSString.class] || !id_.length) {
        id_ = NSUUID.UUID.UUIDString;
        HPTSetPref(HelixPlayDeviceKey, id_);
    }
    return id_;
}

static NSString *HPTString(id value) { return [value isKindOfClass:NSString.class] ? value : [value isKindOfClass:NSNumber.class] ? [value stringValue] : nil; }

// MARK: - Peers, members, requests

@interface HelixPlayPeer ()
@property (readwrite, copy) NSString *peerID, *deviceID, *name, *helixVersion, *address;
@property (readwrite, copy, nullable) NSString *game, *gameBundle, *mode;
@property (readwrite) NSInteger protocolVersion, players, joined;
@property (readwrite) BOOL hosting, viaTailscale;
@end

@implementation HelixPlayPeer
+ (instancetype)peerWithPresence:(NSDictionary *)p address:(NSString *)address tailscale:(BOOL)tailscale {
    NSString *device = HPTString(p[@"id"]);
    if (!device.length) return nil;
    HelixPlayPeer *peer = [HelixPlayPeer new];
    peer.deviceID = device;
    peer.peerID = [NSString stringWithFormat:@"%@|%@", tailscale ? @"ts" : @"near", address];
    peer.name = HPTString(p[@"n"]).length ? HPTString(p[@"n"]) : @"Someone";
    peer.helixVersion = HPTString(p[@"v"]) ?: @"?";
    peer.protocolVersion = HPTString(p[@"p"]).integerValue;
    peer.game = HPTString(p[@"g"]).length ? HPTString(p[@"g"]) : nil;
    peer.gameBundle = HPTString(p[@"b"]).length ? HPTString(p[@"b"]) : nil;
    peer.mode = HPTString(p[@"m"]).length ? HPTString(p[@"m"]) : nil;
    peer.hosting = [HPTString(p[@"h"]) isEqualToString:@"1"];
    peer.players = HPTString(p[@"s"]).integerValue;
    peer.joined = HPTString(p[@"j"]).integerValue;
    peer.address = address;
    peer.viaTailscale = tailscale;
    return peer;
}
- (BOOL)compatible { return self.protocolVersion == HelixPlayProtocol && [self.helixVersion isEqualToString:HelixPlayTogether.helixVersion]; }
@end

@interface HelixPlayMember ()
@property (readwrite) NSInteger player;
@property (readwrite, copy) NSString *name;
@property (readwrite) BOOL isMe;
@end
@implementation HelixPlayMember
@end

@interface HelixPlayRequest ()
@property (readwrite, copy) NSString *requestID, *name, *helixVersion;
@end
@implementation HelixPlayRequest
@end

// MARK: - Links

/// One TCP connection (and, once in a session, its UDP path): a guest on the host, the host on a guest, or a
/// presence probe.
@interface HPTLink : NSObject
@property (nonatomic, strong) nw_connection_t tcp;
@property (nonatomic, strong) nw_connection_t udp;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, copy) NSString *deviceID, *name, *version, *requestID, *label;
@property (nonatomic, copy) NSString *probeAddress;     // a Tailscale presence probe
@property (nonatomic, copy) NSString *reachAddress;     // where a moved probe actually connected (host:port)
@property (nonatomic, copy) NSString *joinAddress;      // typed or Tailscale address joined (to remember it)
@property (nonatomic, copy) NSString *endedBecause;     // set when the other side said why it's closing
@property (nonatomic) NSInteger player;                 // -1 until accepted
@property (nonatomic) uint32_t token;
@property (nonatomic) double lastHeard;                // CACurrentMediaTime of the last thing received
@property (nonatomic) double lastGameHeard;            // ...and of the last game datagram
@property (nonatomic) double rtt;                     // data channel round trip in ms: the best of the last 5; 0 until measured
@property (nonatomic, strong) NSMutableArray<NSNumber *> *rttSamples;
@property (nonatomic) BOOL closed, udpReady, ready;
@end
@implementation HPTLink
- (instancetype)init { if ((self = [super init])) { _buffer = [NSMutableData data]; _player = -1; } return self; }
@end

/// Where a game datagram goes, copied out of the links so a game can send from its own thread without waiting
/// for Helix's network queue (a keyframe's hundreds of packets used to hold up the sound behind them).
@interface HPTRoute : NSObject
@property (nonatomic, strong) nw_connection_t udp;
@property (nonatomic) NSInteger player;
@property (nonatomic) uint32_t token;
@end
@implementation HPTRoute
@end

// MARK: - Game callbacks

static HelixPlayCallbacks HPTCallbacks;
static void *const HPTQueueKey = (void *)&HPTQueueKey;
static void *HPTCallbackContext;
static BOOL HPTRegistered;
// Helix's own stream (HelixPlayStream.mm, mode "stream"): gets every event the game gets, on the same queue.
static HelixPlayCallbacks HPTStreamCallbacks;
static void *HPTStreamContext;
static BOOL HPTStreamRegistered;

/// The game's callbacks all run here, one at a time and in order, so a slow one never holds up the network.
static dispatch_queue_t HPTGameQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.E5N97.helix.playTogether.game",
                                  dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    });
    return q;
}
/// Calls the game on its queue: `cb` and `ctx` are the callbacks and context as they are now.
#define HPTCallGame(...) do { if (HPTRegistered) { HelixPlayCallbacks cb = HPTCallbacks; void *ctx = HPTCallbackContext; \
    dispatch_async(HPTGameQueue(), ^{ __VA_ARGS__; }); } \
    if (HPTStreamRegistered) { HelixPlayCallbacks cb = HPTStreamCallbacks; void *ctx = HPTStreamContext; \
    dispatch_async(HPTGameQueue(), ^{ __VA_ARGS__; }); } } while (0)

// MARK: - Core

typedef NS_ENUM(NSInteger, HPTRole) { HPTRoleNone, HPTRoleHost, HPTRoleGuest };

@interface HelixPlayTogether ()
@property (readwrite) HelixPlayState state;
@property (readwrite) NSArray<HelixPlayPeer *> *nearby, *tailscalePeers;
@property (readwrite) BOOL tailscaleConnected;
@property (readwrite, copy) NSString *tailscaleAddress, *tailscaleName, *sessionName, *status, *sessionGame, *sessionMode;
@property (readwrite) uint16_t port;
@property (readwrite) NSArray<HelixPlayMember *> *members;
@property (readwrite) NSArray<HelixPlayRequest *> *requests;
@property (readwrite) NSNumber *controlPing, *dataPing;
@end

@implementation HelixPlayTogether {
    dispatch_queue_t _q;
    BOOL _started;
    nw_listener_t _listener, _udpListener;
    nw_browser_t _browser;
    dispatch_source_t _timer;
    NSUInteger _ticks;
    NSUInteger _listenerRetries;
    uint16_t _tcpPort, _udpPort;

    // What this device is playing (its presence).
    NSString *_game, *_bundle, *_mode;
    NSInteger _players;

    // The session.
    HPTRole _role;
    NSString *_hostGame, *_hostBundle, *_hostMode, *_hostName;
    NSString *_pendingDevice, *_pendingLabel;   // guest: join this device once it hosts (the session follows the game)
    NSTimeInterval _pendingUntil;
    NSInteger _hostPlayers;
    NSMutableArray<HPTLink *> *_links;       // host: every guest connection, pending or in
    HPTLink *_hostLink;                      // guest: the connection to the host
    NSInteger _me;                           // this player's number, -1 outside a session
    NSArray<NSDictionary *> *_memberList;    // [{p, n}]
    NSString *_statusText;
    NSMutableDictionary<NSString *, NSNumber *> *_pings;
    NSNumber *_controlRTT, *_dataRTT;

    NSMutableDictionary<NSString *, HelixPlayPeer *> *_nearbyPeers;   // by Bonjour service name
    NSMutableDictionary<NSString *, NSNumber *> *_seen;               // service → discovery round it was last seen in
    NSUInteger _round;
    nw_path_monitor_t _pathMonitor;
    NSString *_pathSummary;
    nw_browser_state_t _browserState;
    _Atomic(NSUInteger) _sentData, _sentDataBytes;   // games send from their own threads
    NSUInteger _gotData, _gotDataBytes, _sentControl, _gotControl;
    os_unfair_lock _routeLock;
    NSArray<HPTRoute *> *_routes;   // under _routeLock: where game datagrams go
    NSInteger _routeMe;             // under _routeLock: this player's number, -1 when not in a session
    NSMutableDictionary<NSString *, HelixPlayPeer *> *_tsPeers;       // by address
    NSMutableSet<NSString *> *_probing;
    NSString *_tsAddress, *_tsName;
}

+ (instancetype)shared {
    static HelixPlayTogether *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [HelixPlayTogether new];
    });
    // The stream module registers with `shared` itself, so outside the once (it runs once on its own).
    HelixPlayStreamAttach();
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _q = dispatch_queue_create("com.E5N97.helix.playTogether", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_q, HPTQueueKey, HPTQueueKey, NULL);
        _links = [NSMutableArray array];
        _pings = [NSMutableDictionary dictionary];
        _nearbyPeers = [NSMutableDictionary dictionary];
        _seen = [NSMutableDictionary dictionary];
        _tsPeers = [NSMutableDictionary dictionary];
        _probing = [NSMutableSet set];
        _me = -1;
        _routeMe = -1;
        _routeLock = OS_UNFAIR_LOCK_INIT;
        _memberList = @[];
        _nearby = @[]; _tailscalePeers = @[]; _members = @[]; _requests = @[];
        _state = HelixPlayStateOff;
        // Back from the background: Bonjour may have stopped while Helix was suspended.
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            dispatch_async(self->_q, ^{ [self restartDiscovery:@"back in the foreground"]; });
        }];
    }
    return self;
}

+ (BOOL)enabled { return [HPTPref(HelixPlayEnabledKey) boolValue]; }

+ (NSString *)helixVersion {
    static NSString *version;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Helix.app itself: this code is in Helix.app/Frameworks/LiveContainerShared.framework, whichever process it
        // runs in (Helix, a full-screen game, or a game in a window's LiveProcess, whose own bundle says 1.0).
        NSURL *url = [NSBundle bundleForClass:HelixPlayTogether.class].bundleURL;
        while (url.path.length > 1 && ![url.pathExtension isEqualToString:@"app"]) url = url.URLByDeletingLastPathComponent;
        NSBundle *helix = [url.pathExtension isEqualToString:@"app"] ? [NSBundle bundleWithURL:url] : nil;
        NSBundle *info = helix ?: NSUserDefaults.lcMainBundle ?: NSBundle.mainBundle;
        NSString *shortVersion = [info objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
        NSString *build = [info objectForInfoDictionaryKey:@"CFBundleVersion"];
        // Version and build: two test builds of the same version can still differ.
        version = build.length ? [NSString stringWithFormat:@"%@ (build %@)", shortVersion, build] : shortVersion;
    });
    return version;
}

+ (NSString *)displayName {
    NSString *name = HPTString(HPTPref(HelixPlayNameKey));
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return name.length ? name : UIDevice.currentDevice.name;
}

// MARK: Publishing to the main queue

/// Copies where game datagrams go, for games sending from their own threads. On the queue, whenever links change.
- (void)refreshRoutes {
    NSMutableArray<HPTRoute *> *routes = [NSMutableArray array];
    NSArray<HPTLink *> *links = _role == HPTRoleGuest ? (_hostLink ? @[_hostLink] : @[]) : _role == HPTRoleHost ? _links : @[];
    for (HPTLink *l in links) {
        if (!l.udp || l.closed || (_role == HPTRoleHost && l.player <= 0)) continue;
        HPTRoute *r = [HPTRoute new];
        r.udp = l.udp; r.token = l.token; r.player = _role == HPTRoleGuest ? 0 : l.player;
        [routes addObject:r];
    }
    os_unfair_lock_lock(&_routeLock);
    _routes = routes;
    _routeMe = _me;
    os_unfair_lock_unlock(&_routeLock);
}

/// A game datagram, sent from the caller's thread (nw_connection_send is safe from any thread). A guest sends
/// everything to the host, which passes on what's for others.
- (int)sendGameNow:(const void *)bytes length:(size_t)length to:(int)player {
    os_unfair_lock_lock(&_routeLock);
    NSArray<HPTRoute *> *routes = _routes;
    NSInteger me = _routeMe;
    os_unfair_lock_unlock(&_routeLock);
    if (me < 0) return -1;
    BOOL guest = me != 0;
    int sent = 0;
    for (HPTRoute *r in routes) {
        if (!guest && player >= 0 && r.player != player) continue;
        size_t size = 5 + 2 + length;
        uint8_t *packet = malloc(size);
        if (!packet) return -1;
        packet[0] = HPTDatagramGame;
        packet[1] = (uint8_t)(r.token >> 24); packet[2] = (uint8_t)(r.token >> 16); packet[3] = (uint8_t)(r.token >> 8); packet[4] = (uint8_t)r.token;
        packet[5] = (uint8_t)me; packet[6] = player < 0 ? HPTEveryone : (uint8_t)player;
        memcpy(packet + 7, bytes, length);
        dispatch_data_t data = dispatch_data_create(packet, size, NULL, DISPATCH_DATA_DESTRUCTOR_FREE);
        nw_connection_send(r.udp, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {});
        _sentData++; _sentDataBytes += 2 + length;
        sent++;
    }
    return sent ? 0 : -1;
}

- (void)publish {
    [self refreshRoutes];
    HelixPlayState state = !_started ? HelixPlayStateOff
        : _role == HPTRoleHost ? HelixPlayStateHosting
        : _role == HPTRoleGuest ? (_me >= 0 ? HelixPlayStateJoined : HelixPlayStateJoining)
        : HelixPlayStateIdle;

    // One entry per device (Helix and a game in a Helix window both advertise): the one hosting, or playing.
    NSMutableDictionary<NSString *, HelixPlayPeer *> *byDevice = [NSMutableDictionary dictionary];
    for (HelixPlayPeer *p in _nearbyPeers.allValues) {
        HelixPlayPeer *seen = byDevice[p.deviceID];
        if (!seen || (p.hosting && !seen.hosting) || (p.hosting == seen.hosting && p.game && !seen.game)) byDevice[p.deviceID] = p;
    }
    NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)];
    NSArray *nearby = [byDevice.allValues sortedArrayUsingDescriptors:@[byName]];
    NSMutableArray *ts = [NSMutableArray array];
    for (HelixPlayPeer *p in _tsPeers.allValues) if (!byDevice[p.deviceID]) [ts addObject:p];   // already nearby
    NSArray *tailscale = [ts sortedArrayUsingDescriptors:@[byName]];

    NSMutableArray *members = [NSMutableArray array];
    for (NSDictionary *m in _memberList) {
        HelixPlayMember *member = [HelixPlayMember new];
        member.player = [m[@"p"] integerValue];
        member.name = HPTString(m[@"n"]) ?: @"Player";
        member.isMe = member.player == _me;
        [members addObject:member];
    }
    NSMutableArray *requests = [NSMutableArray array];
    for (HPTLink *l in _links) if (l.requestID && l.player < 0 && !l.closed) {
        HelixPlayRequest *r = [HelixPlayRequest new];
        r.requestID = l.requestID; r.name = l.name ?: @"Someone"; r.helixVersion = l.version ?: @"?";
        [requests addObject:r];
    }
    NSString *session = _role == HPTRoleNone ? nil
        : [NSString stringWithFormat:@"%@'s %@", _role == HPTRoleHost ? HelixPlayTogether.displayName : (_hostName ?: @"host"), _hostGame ?: @"session"];
    NSString *status = _statusText, *tsAddress = _tsAddress, *tsName = _tsName, *game = _hostGame, *mode = _hostMode;
    NSNumber *control = _controlRTT, *data = _dataRTT;
    uint16_t port = _tcpPort;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.state = state;
        self.nearby = nearby;
        self.tailscalePeers = tailscale;
        self.tailscaleConnected = tsAddress != nil;
        self.tailscaleAddress = tsAddress;
        self.tailscaleName = tsName;
        self.port = port;
        self.sessionName = session;
        self.sessionGame = game;
        self.sessionMode = mode;
        self.members = members;
        self.requests = requests;
        self.status = status;
        self.controlPing = control;
        self.dataPing = data;
        [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherChanged object:self];
    });
}

/// Something the player should see (a toast in a game, a line in Helix).
- (void)tell:(NSString *)text {
    _statusText = text;
    HelixPlayTogetherLog(@"%@", text);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherMessage object:text];
    });
}

// MARK: Starting and stopping

- (void)startWithGame:(NSString *)game bundle:(NSString *)bundle mode:(NSString *)mode players:(NSInteger)players {
    dispatch_async(_q, ^{
        self->_game = game; self->_bundle = bundle; self->_mode = mode; self->_players = players;
        if (!HelixPlayTogether.enabled) { [self stopNow]; return; }
        if (!self->_started) {
            self->_started = YES;
            HelixPlayTogetherLog(@"Starting (Helix %@, %@, %@ %@, name \"%@\", device %@)", HelixPlayTogether.helixVersion,
                                 game ? [NSString stringWithFormat:@"playing %@", game] : @"in Helix",
                                 UIDevice.currentDevice.model, UIDevice.currentDevice.systemVersion,
                                 HelixPlayTogether.displayName, [HPTDeviceID() substringToIndex:8]);
            [self startListener:YES];
            [self startBrowser];
            [self startPathMonitor];
            [self startTimer];
        } else {
            [self advertise];
        }
        [self publish];
    });
}

- (void)refresh {
    dispatch_async(_q, ^{
        if (!HelixPlayTogether.enabled) { [self stopNow]; return; }
        [self restartDiscovery:@"refresh"];
        [self publish];
    });
}

/// Looks for others afresh and announces this Helix again. Bonjour on iOS can quietly stop finding or being
/// found after the app was in the background or the network changed; this is what toggling did by hand.
- (void)restartDiscovery:(NSString *)why {
    if (!_started) return;
    if (![why hasPrefix:@"every"]) HelixPlayTogetherLog(@"Looking again (%@)", why);
    if (_browser) nw_browser_cancel(_browser);
    _browser = nil;
    NSUInteger round = ++_round;
    [self startBrowser];
    if (_listener) [self advertise];
    else [self startListener:YES];
    // Anyone not seen again within a few seconds has gone.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), _q, ^{
        if (round != self->_round) return;
        NSMutableArray *gone = [NSMutableArray array];
        for (NSString *service in self->_nearbyPeers) if (self->_seen[service].unsignedIntegerValue < round) [gone addObject:service];
        if (!gone.count) return;
        for (NSString *service in gone) {
            HelixPlayTogetherLog(@"Nearby: %@ has gone", self->_nearbyPeers[service].name);
            [self->_nearbyPeers removeObjectForKey:service];
            [self->_seen removeObjectForKey:service];
        }
        [self publish];
    });
}

- (void)startPathMonitor {
    nw_path_monitor_t monitor = nw_path_monitor_create();
    _pathMonitor = monitor;
    nw_path_monitor_set_queue(monitor, _q);
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        if (monitor != self->_pathMonitor) return;
        NSMutableArray *names = [NSMutableArray array];
        nw_path_enumerate_interfaces(path, ^bool(nw_interface_t interface) {
            [names addObject:@(nw_interface_get_name(interface))];
            return true;
        });
        NSString *status = nw_path_get_status(path) == nw_path_status_satisfied ? @"online" : @"offline";
        NSString *summary = [NSString stringWithFormat:@"%@ via %@", status, names.count ? [names componentsJoinedByString:@", "] : @"nothing"];
        if ([summary isEqualToString:self->_pathSummary]) return;
        BOOL first = self->_pathSummary == nil;
        self->_pathSummary = summary;
        HelixPlayTogetherLog(@"Network: %@", summary);
        if (!first) [self restartDiscovery:@"the network changed"];
    });
    nw_path_monitor_start(monitor);
}

- (void)stop { dispatch_async(_q, ^{ [self stopNow]; }); }

- (void)stopNow {
    if (_role != HPTRoleNone) [self leaveNow:YES];
    if (_listener) nw_listener_cancel(_listener);
    if (_udpListener) nw_listener_cancel(_udpListener);
    if (_browser) nw_browser_cancel(_browser);
    if (_timer) dispatch_source_cancel(_timer);
    if (_pathMonitor) nw_path_monitor_cancel(_pathMonitor);
    if (_started) HelixPlayTogetherLog(@"Stopped");
    HPTNoteGamePort(0);
    _listener = nil; _udpListener = nil; _browser = nil; _timer = nil; _pathMonitor = nil; _pathSummary = nil;
    [_seen removeAllObjects];
    _tcpPort = 0; _udpPort = 0;
    [_nearbyPeers removeAllObjects];
    [_tsPeers removeAllObjects];
    _tsAddress = nil; _tsName = nil;
    _started = NO;
    [self publish];
}

// MARK: Listening and advertising

static nw_parameters_t HPTTCPParameters(void) {
    nw_parameters_t p = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_include_peer_to_peer(p, true);
    return p;
}

static nw_parameters_t HPTUDPParameters(void) {
    nw_parameters_t p = nw_parameters_create_secure_udp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_include_peer_to_peer(p, true);
    // Games stream picture and sound over UDP: ask Wi-Fi (WMM) to treat it like a video call, ahead of downloads.
    nw_parameters_set_service_class(p, nw_service_class_interactive_video);
    return p;
}

/// Port 47823 so Tailscale friends can join by name alone; any free port when it's taken (another Helix
/// process on this device, or a second simulator on the same Mac).
- (void)startListener:(BOOL)fixedPort {
    char port[8];
    snprintf(port, sizeof port, "%u", HelixPlayPort);
    nw_listener_t listener = fixedPort ? nw_listener_create_with_port(port, HPTTCPParameters()) : nw_listener_create(HPTTCPParameters());
    if (!listener) { if (fixedPort) [self startListener:NO]; return; }
    _listener = listener;
    nw_listener_set_queue(listener, _q);
    nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t error) {
        if (listener != self->_listener) return;
        if (state == nw_listener_state_waiting) HelixPlayTogetherLog(@"Listener waiting (%@): is Local Network allowed for Helix?", HPTErr(error));
        if (state == nw_listener_state_failed) HelixPlayTogetherLog(@"Listener failed (%@)", HPTErr(error));
        if (state == nw_listener_state_ready) {
            self->_tcpPort = nw_listener_get_port(listener);
            self->_listenerRetries = 0;
            HelixPlayTogetherLog(@"Listening on port %u", self->_tcpPort);
            // A game beside Helix (the usual port was taken): let Helix send Tailscale friends here.
            if (self->_game.length && self->_tcpPort != HelixPlayPort) {
                HPTNoteGamePort(self->_tcpPort);
                HelixPlayTogetherLog(@"Helix will send Tailscale friends to this game (port %u)", self->_tcpPort);
            }
            if (!self->_udpListener) [self startUDPListener:YES];
            [self publish];
        } else if (state == nw_listener_state_failed) {
            nw_listener_cancel(listener);
            self->_listener = nil;
            int code = error ? nw_error_get_error_code(error) : 0;
            // -65570: Local Network refused. Anything else (often -65569, the system's Bonjour connection dropped
            // while Helix was in the background) mends itself: start again in a moment, on the usual port.
            if (code == -65570) [self tell:@"Play Together can't use the local network. Allow Local Network for Helix in Settings."];
            else if (fixedPort && code != -65569) [self startListener:NO];
            else if (++self->_listenerRetries <= 10) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), self->_q, ^{
                    if (self->_started && !self->_listener) [self startListener:YES];
                });
            } else [self tell:@"Play Together couldn't start listening. Turn it off and on again in Settings → Play Together."];
        }
    });
    nw_listener_set_new_connection_handler(listener, ^(nw_connection_t connection) { [self accepted:connection]; });
    [self advertise];
    nw_listener_start(listener);
}

- (void)startUDPListener:(BOOL)samePort {
    char port[8];
    snprintf(port, sizeof port, "%u", _tcpPort);
    nw_listener_t listener = samePort ? nw_listener_create_with_port(port, HPTUDPParameters()) : nw_listener_create(HPTUDPParameters());
    if (!listener) { if (samePort) [self startUDPListener:NO]; return; }
    _udpListener = listener;
    nw_listener_set_queue(listener, _q);
    nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t error) {
        if (listener != self->_udpListener) return;
        if (state == nw_listener_state_ready) {
            self->_udpPort = nw_listener_get_port(listener);
            HelixPlayTogetherLog(@"Data channel on port %u", self->_udpPort);
        }
        else if (state == nw_listener_state_failed) {
            HelixPlayTogetherLog(@"Data channel failed (%@)", HPTErr(error));
            nw_listener_cancel(listener);
            self->_udpListener = nil;
            if (samePort) [self startUDPListener:NO];
        }
    });
    nw_listener_set_new_connection_handler(listener, ^(nw_connection_t connection) {
        nw_connection_set_queue(connection, self->_q);
        nw_connection_start(connection);
        [self receiveHostDatagrams:connection link:nil];
    });
    nw_listener_start(listener);
}

/// What others see in their Nearby list.
- (NSDictionary<NSString *, NSString *> *)presence {
    NSString *(^clip)(NSString *) = ^NSString *(NSString *s) { return s.length > 60 ? [s substringToIndex:60] : (s ?: @""); };
    BOOL hosting = _role == HPTRoleHost;
    NSInteger joined = hosting ? (NSInteger)_memberList.count : 0;
    return @{
        @"id": HPTDeviceID(),
        @"n": clip(HelixPlayTogether.displayName),
        @"v": HelixPlayTogether.helixVersion,
        @"p": [NSString stringWithFormat:@"%ld", (long)HelixPlayProtocol],
        @"g": clip(hosting ? _hostGame : _game),
        @"b": clip(hosting ? _hostBundle : _bundle),
        @"m": (hosting ? _hostMode : _mode) ?: @"",
        @"h": hosting ? @"1" : @"0",
        @"s": [NSString stringWithFormat:@"%ld", (long)(hosting ? _hostPlayers : _players)],
        @"j": [NSString stringWithFormat:@"%ld", (long)joined],
    };
}

- (void)advertise {
    if (!_listener) return;
    // Unique per process: Helix and a game in a Helix window on the same device both advertise.
    NSString *name = [NSString stringWithFormat:@"%@-%d", [HPTDeviceID() substringToIndex:8], getpid()];
    nw_advertise_descriptor_t descriptor = nw_advertise_descriptor_create_bonjour_service(name.UTF8String, HPTService, NULL);
    nw_txt_record_t txt = nw_txt_record_create_dictionary();
    [[self presence] enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        NSData *bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
        nw_txt_record_set_key(txt, key.UTF8String, bytes.bytes, bytes.length);
    }];
    nw_advertise_descriptor_set_txt_record_object(descriptor, txt);
    nw_listener_set_advertise_descriptor(_listener, descriptor);
}

// MARK: Browsing

static NSDictionary<NSString *, NSString *> *HPTReadTXT(nw_txt_record_t txt) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (!txt) return d;
    nw_txt_record_apply(txt, ^bool(const char *key, nw_txt_record_find_key_t found, const uint8_t *value, size_t length) {
        if (found == nw_txt_record_find_key_non_empty_value) {
            NSString *s = [[NSString alloc] initWithBytes:value length:length encoding:NSUTF8StringEncoding];
            if (s) d[@(key)] = s;
        }
        return true;
    });
    return d;
}

static NSString *HPTServiceName(nw_endpoint_t endpoint) {
    const char *name = endpoint ? nw_endpoint_get_bonjour_service_name(endpoint) : NULL;
    return name ? @(name) : nil;
}

- (void)startBrowser {
    nw_browse_descriptor_t descriptor = nw_browse_descriptor_create_bonjour_service(HPTService, "local.");
    nw_browse_descriptor_set_include_txt_record(descriptor, true);
    nw_parameters_t parameters = nw_parameters_create();
    nw_parameters_set_include_peer_to_peer(parameters, true);
    nw_browser_t browser = nw_browser_create(descriptor, parameters);
    _browser = browser;
    nw_browser_set_queue(browser, _q);
    NSString *me = HPTDeviceID();
    nw_browser_set_browse_results_changed_handler(browser, ^(nw_browse_result_t old, nw_browse_result_t new_, bool batchComplete) {
        if (browser != self->_browser) return;
        if (old && !new_) {
            // Bonjour reports a service as gone and back when its TXT changes or it moves between interfaces,
            // so wait a moment before dropping it from the list.
            NSString *service = HPTServiceName(nw_browse_result_copy_endpoint(old));
            HelixPlayPeer *gone = service ? self->_nearbyPeers[service] : nil;
            if (gone) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), self->_q, ^{
                if (self->_nearbyPeers[service] != gone) return;
                [self->_nearbyPeers removeObjectForKey:service];
                [self publish];
            });
        }
        if (new_) {
            NSString *service = HPTServiceName(nw_browse_result_copy_endpoint(new_));
            NSDictionary *txt = HPTReadTXT(nw_browse_result_copy_txt_record_object(new_));
            HelixPlayPeer *peer = service ? [HelixPlayPeer peerWithPresence:txt address:service tailscale:NO] : nil;
            if (peer && ![peer.deviceID isEqualToString:me]) {
                HelixPlayPeer *before = self->_nearbyPeers[service];
                if (!before || before.hosting != peer.hosting || ![before.name isEqualToString:peer.name] || !(before.game == peer.game || [before.game isEqualToString:peer.game]))
                    HelixPlayTogetherLog(@"Nearby: %@ (%@)%@%@, Helix %@", peer.name, service, peer.game ? [@" playing " stringByAppendingString:peer.game] : @"",
                                         peer.hosting ? @", hosting" : @"", peer.helixVersion);
                self->_nearbyPeers[service] = peer;
                self->_seen[service] = @(self->_round);
            }
        }
        if (batchComplete) { [self tryPendingJoin]; [self publish]; }
    });
    nw_browser_set_state_changed_handler(browser, ^(nw_browser_state_t state, nw_error_t error) {
        if (browser != self->_browser) return;
        if (state != self->_browserState) {
            self->_browserState = state;
            NSString *name = state == nw_browser_state_ready ? @"looking" : state == nw_browser_state_waiting ? @"waiting" : state == nw_browser_state_failed ? @"failed" : state == nw_browser_state_cancelled ? @"stopped" : @"starting";
            HelixPlayTogetherLog(@"Nearby search: %@%@", name, error ? [NSString stringWithFormat:@" (%@)", HPTErr(error)] : @"");
        }
        if (state != nw_browser_state_failed && state != nw_browser_state_waiting) return;
        // Try again shortly (the network changed, Local Network was just allowed, or it was refused).
        nw_browser_cancel(browser);
        self->_browser = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), self->_q, ^{
            if (self->_started && !self->_browser) [self startBrowser];
        });
    });
    nw_browser_start(browser);
}

// MARK: Tailscale

/// This device's address on the Tailscale app's VPN (100.64.0.0/10), if it's on.
static NSString *HPTTailscaleAddress(void) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return nil;
    NSString *found = nil;
    for (struct ifaddrs *i = list; i && !found; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET) continue;
        uint32_t a = ntohl(((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr);
        if ((a & 0xFFC00000) != 0x64400000) continue;
        char text[INET_ADDRSTRLEN];
        if (inet_ntop(AF_INET, &((struct sockaddr_in *)i->ifa_addr)->sin_addr, text, sizeof text)) found = @(text);
    }
    freeifaddrs(list);
    return found;
}

- (void)startTimer {
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _q);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(_timer, ^{ [self tick]; });
    dispatch_resume(_timer);
}

- (void)tick {
    _ticks++;
    // Once a second in a session (the timer ticks every 5).
    [self measureRoundTrips];
    if (_role != HPTRoleNone) for (int i = 1; i < 5; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)i * NSEC_PER_SEC), _q, ^{ [self measureRoundTrips]; [self dropSilentLinks]; });
    [self dropSilentLinks];
    [self tryPendingJoin];
    // Every 30 seconds outside a session: look again, so a missed or stale Bonjour result fixes itself.
    if (_ticks % 6 == 0 && _role == HPTRoleNone) [self restartDiscovery:@"every 30 seconds"];
    if (_sentData || _gotData || _sentControl || _gotControl) {
        HelixPlayTogetherLog(@"Last 5 s: data sent %lu (%lu KB), got %lu (%lu KB); control sent %lu, got %lu",
                             (unsigned long)_sentData, (unsigned long)(_sentDataBytes / 1024), (unsigned long)_gotData,
                             (unsigned long)(_gotDataBytes / 1024), (unsigned long)_sentControl, (unsigned long)_gotControl);
        _sentData = _sentDataBytes = _gotData = _gotDataBytes = _sentControl = _gotControl = 0;
    }
    NSString *address = HPTTailscaleAddress();
    if (!(address == _tsAddress || [address isEqualToString:_tsAddress])) {
        _tsAddress = address;
        _tsName = nil;
        if (!address) [_tsPeers removeAllObjects];
        else {
            // Its MagicDNS name, through Tailscale's resolver.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                struct sockaddr_in sin = { .sin_len = sizeof sin, .sin_family = AF_INET };
                inet_pton(AF_INET, address.UTF8String, &sin.sin_addr);
                char host[NI_MAXHOST];
                if (getnameinfo((struct sockaddr *)&sin, sizeof sin, host, sizeof host, NULL, 0, NI_NAMEREQD) != 0) return;
                NSString *name = [@(host) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]];
                dispatch_async(self->_q, ^{ if ([self->_tsAddress isEqualToString:address]) { self->_tsName = name; [self publish]; } });
            });
            _ticks = 0;
        }
        [self publish];
    }
    // Every 15 seconds: which Tailscale addresses joined before are running Helix now.
    if (_tsAddress && _ticks % 3 == 0) {
        NSArray *recent = HPTRecentHosts();
        if ([recent isKindOfClass:NSArray.class]) for (NSString *a in recent) if ([a isKindOfClass:NSString.class]) [self probe:a];
    }
}

- (void)forgetTailscaleAddress:(NSString *)address {
    dispatch_async(_q, ^{
        NSMutableArray *recent = [HPTRecentHosts() mutableCopy];
        [recent removeObject:address];
        HPTSetPref(HelixPlayRecentKey, recent);
        [self->_tsPeers removeObjectForKey:address];
        [self publish];
    });
}

- (void)remember:(NSString *)address {
    NSMutableArray *recent = [HPTRecentHosts() mutableCopy];
    [recent removeObject:address];
    [recent insertObject:address atIndex:0];
    while (recent.count > 8) [recent removeLastObject];
    HPTSetPref(HelixPlayRecentKey, recent);
}

/// "host", "host:port", "1.2.3.4:5", "[fd7a::1]:5" → endpoint.
static nw_endpoint_t HPTEndpoint(NSString *text, NSString **label) {
    NSString *host = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *port = [NSString stringWithFormat:@"%u", HelixPlayPort];
    if ([host hasPrefix:@"["]) {
        NSRange close = [host rangeOfString:@"]"];
        if (close.location == NSNotFound) return nil;
        NSString *rest = [host substringFromIndex:close.location + 1];
        host = [host substringWithRange:NSMakeRange(1, close.location - 1)];
        if ([rest hasPrefix:@":"] && rest.length > 1) port = [rest substringFromIndex:1];
    } else if ([host componentsSeparatedByString:@":"].count == 2) {
        NSArray *parts = [host componentsSeparatedByString:@":"];
        host = parts[0];
        if ([parts[1] length]) port = parts[1];
    }
    if (!host.length || port.integerValue <= 0 || port.integerValue > 65535) return nil;
    if (label) *label = host;
    return nw_endpoint_create_host(host.UTF8String, port.UTF8String);
}

static BOOL HPTLooksTailscale(NSString *address) {
    return [address hasPrefix:@"100."] || [address containsString:@".ts.net"] || [address hasPrefix:@"fd7a:"] || [address hasPrefix:@"[fd7a:"];
}

- (void)probe:(NSString *)address { [self probe:address via:nil]; }

/// `via`: where to connect instead, when Helix there said its game is on another port.
- (void)probe:(NSString *)address via:(NSString *)via {
    if ([_probing containsObject:address]) return;
    nw_endpoint_t endpoint = HPTEndpoint(via ?: address, NULL);
    if (!endpoint) return;
    [_probing addObject:address];
    HPTLink *link = [HPTLink new];
    link.probeAddress = address;
    link.reachAddress = via;
    link.tcp = nw_connection_create(endpoint, HPTTCPParameters());
    [self open:link hello:@"presence"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), _q, ^{
        if (link.closed) return;
        [self->_tsPeers removeObjectForKey:address];
        [self close:link];
        [self publish];
    });
}

// MARK: Connections

- (void)send:(HPTLink *)link kind:(uint8_t)kind payload:(NSData *)payload then:(void (^)(void))then {
    if (!link.tcp || link.closed) return;
    uint8_t header[5] = { kind, (uint8_t)(payload.length >> 24), (uint8_t)(payload.length >> 16), (uint8_t)(payload.length >> 8), (uint8_t)payload.length };
    NSMutableData *frame = [NSMutableData dataWithBytes:header length:5];
    [frame appendData:payload];
    dispatch_data_t data = dispatch_data_create(frame.bytes, frame.length, _q, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(link.tcp, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) { if (then) then(); });
}

- (void)send:(HPTLink *)link message:(NSDictionary *)message {
    [self send:link message:message then:nil];
}

- (void)send:(HPTLink *)link message:(NSDictionary *)message then:(void (^)(void))then {
    NSData *json = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (json) [self send:link kind:HPTFrameHelix payload:json then:then];
}

- (void)sendDatagram:(HPTLink *)link kind:(uint8_t)kind payload:(NSData *)payload {
    if (!link.udp || link.closed) return;
    uint8_t header[5] = { kind, (uint8_t)(link.token >> 24), (uint8_t)(link.token >> 16), (uint8_t)(link.token >> 8), (uint8_t)link.token };
    NSMutableData *packet = [NSMutableData dataWithBytes:header length:5];
    if (payload) [packet appendData:payload];
    dispatch_data_t data = dispatch_data_create(packet.bytes, packet.length, _q, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(link.udp, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {});
}

- (NSDictionary *)hello:(NSString *)want {
    NSMutableDictionary *hello = [[self presence] mutableCopy];
    hello[@"t"] = @"hello";
    hello[@"want"] = want;
    return hello;
}

/// Starts an outgoing connection and says hello once it's up.
- (void)open:(HPTLink *)link hello:(NSString *)want {
    nw_connection_set_queue(link.tcp, _q);
    nw_connection_set_state_changed_handler(link.tcp, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_ready) { link.ready = YES; [self send:link message:[self hello:want]]; }
        else if (state == nw_connection_state_failed || state == nw_connection_state_cancelled) {
            if (state == nw_connection_state_failed && !link.probeAddress) HelixPlayTogetherLog(@"Connection to %@ failed (%@)", link.label ?: @"host", HPTErr(error));
            [self closed:link];
        }
        else if (state == nw_connection_state_waiting && !link.probeAddress) {
            HelixPlayTogetherLog(@"Connection to %@ waiting (%@)", link.label ?: @"host", HPTErr(error));
            // No route yet (wrong name, Tailscale off, or the Local Network prompt is still up): give it a moment.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), self->_q, ^{
                if (link.ready || link.closed || link != self->_hostLink) return;
                link.endedBecause = [NSString stringWithFormat:@"Couldn't reach %@. Check you're on the same network, or that Tailscale is on.", link.label ?: @"them"];
                [self close:link];
            });
        }
    });
    nw_connection_start(link.tcp);
    [self receive:link];
}

/// A connection to this Helix: a guest, or someone asking who's here.
- (void)accepted:(nw_connection_t)connection {
    HPTLink *link = [HPTLink new];
    link.tcp = connection;
    [_links addObject:link];
    nw_connection_set_queue(connection, _q);
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_failed || state == nw_connection_state_cancelled) [self closed:link];
    });
    nw_connection_start(connection);
    [self receive:link];
    // Say hello within 10 seconds.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), _q, ^{
        if (!link.closed && !link.deviceID) [self close:link];
    });
}

- (void)receive:(HPTLink *)link {
    nw_connection_receive(link.tcp, 1, 65536, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
        if (link.closed) return;
        if (content) [link.buffer appendData:(NSData *)content];
        while (link.buffer.length >= 5) {
            const uint8_t *b = link.buffer.bytes;
            uint32_t length = (uint32_t)b[1] << 24 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 8 | b[4];
            if (length > (2u << 20)) { [self close:link]; return; }
            if (link.buffer.length < 5 + length) break;
            uint8_t kind = b[0];
            NSData *payload = [link.buffer subdataWithRange:NSMakeRange(5, length)];
            [link.buffer replaceBytesInRange:NSMakeRange(0, 5 + length) withBytes:NULL length:0];
            [self link:link kind:kind payload:payload];
            if (link.closed) return;
        }
        if (complete || error) { [self close:link]; return; }
        [self receive:link];
    });
}

- (void)close:(HPTLink *)link {
    if (link.tcp) nw_connection_cancel(link.tcp);
    [self closed:link];
}

/// A connection ended, whichever side closed it.
- (void)closed:(HPTLink *)link {
    if (link.closed) return;
    link.closed = YES;
    if (link.tcp) nw_connection_cancel(link.tcp);
    if (link.udp) nw_connection_cancel(link.udp);
    if (link.probeAddress) { [_probing removeObject:link.probeAddress]; return; }

    if ([_links containsObject:link]) {
        [_links removeObject:link];
        if (_role == HPTRoleHost && link.player > 0) {
            NSString *name = link.name ?: @"A player";
            NSString *why = link.endedBecause ?: @"disconnected";
            [self tell:[NSString stringWithFormat:@"%@ %@", name, why]];
            NSDictionary *left = @{@"name": name, @"why": why, @"player": @(link.player)};
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherPlayerLeft object:left];
            });
            [self updateMembers];
            int leftPlayer = (int)link.player;
            HPTCallGame(if (cb.playerLeft) cb.playerLeft(leftPlayer, ctx));
        }
        [self publish];
        return;
    }

    if (link == _hostLink) {
        BOOL wasIn = _me >= 0;
        _hostLink = nil;
        _role = HPTRoleNone;
        _me = -1;
        _memberList = @[];
        _hostGame = nil; _hostBundle = nil; _hostMode = nil;
        [self tell:link.endedBecause ?: (wasIn ? [NSString stringWithFormat:@"Lost the connection to %@", link.label ?: @"the host"]
                                              : [NSString stringWithFormat:@"Couldn't reach %@", link.label ?: @"them"])];
        HelixPlayEndReason reason = !wasIn ? HelixPlayEndedNotJoined
            : [link.endedBecause hasSuffix:@"ended the session"] ? HelixPlayEndedHostLeft : HelixPlayEndedLostConnection;
        HPTCallGame(if (cb.ended) cb.ended(reason, ctx));
        // Playing and the host went away (not following the host into another game): the game bar says so.
        if (wasIn && ![link.endedBecause hasSuffix:@"…"]) {
            NSString *name = link.label ?: @"The host";
            NSString *title = reason == HelixPlayEndedHostLeft ? [NSString stringWithFormat:@"%@ ended the session", name]
                                                               : [NSString stringWithFormat:@"%@ has disconnected", name];
            NSDictionary *gone = @{@"name": name, @"title": title};
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherHostGone object:gone];
            });
        }
        [self advertise];
        [self publish];
    }
}

// MARK: Messages

- (void)link:(HPTLink *)link kind:(uint8_t)kind payload:(NSData *)payload {
    link.lastHeard = CACurrentMediaTime();
    if (kind == HPTFrameGame) { [self gameBytes:payload from:link datagram:NO]; return; }
    if (kind != HPTFrameHelix) return;
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil];
    if (![m isKindOfClass:NSDictionary.class]) return;
    NSString *t = HPTString(m[@"t"]);

    if ([t isEqualToString:@"hello"]) [self hostGotHello:m link:link];
    else if ([t isEqualToString:@"moved"]) {
        uint16_t port = [m[@"port"] unsignedShortValue];
        if (!port) return;
        if (link.probeAddress && !link.reachAddress) {
            NSString *address = link.probeAddress;
            [self close:link];
            [self probe:address via:HPTAddressWithPort(address, port)];
        } else if (link == _hostLink && link.joinAddress && _me < 0) {
            NSString *address = link.joinAddress, *label = link.label;
            HelixPlayTogetherLog(@"%@ is playing in a game window: joining it there (port %u)", label ?: address, port);
            link.endedBecause = @"moved";
            _hostLink = nil; _role = HPTRoleNone;
            [self close:link];
            [self join:HPTAddressWithPort(address, port) label:label bonjour:NO remember:address];
        }
    }
    else if ([t isEqualToString:@"presence"]) {
        if (!link.probeAddress) return;
        HelixPlayPeer *peer = [HelixPlayPeer peerWithPresence:m address:link.reachAddress ?: link.probeAddress tailscale:YES];
        if (peer && ![peer.deviceID isEqualToString:HPTDeviceID()]) _tsPeers[link.probeAddress] = peer;
        [self close:link];
        [self publish];
    }
    else if ([t isEqualToString:@"waiting"]) {
        [self tell:[NSString stringWithFormat:@"Waiting for %@ to accept…", link.label ?: @"the host"]];
        [self publish];
    }
    else if ([t isEqualToString:@"welcome"]) [self guestWelcomed:m link:link];
    else if ([t isEqualToString:@"reject"]) {
        NSString *why = HPTString(m[@"why"]);
        NSString *host = link.label ?: @"The host";
        if ([why isEqualToString:@"version"]) {
            NSString *theirs = HPTString(m[@"v"]) ?: @"";
            link.endedBecause = HelixPlayVersionMessage(host, theirs, HelixPlayTogether.helixVersion);
            NSDictionary *info = @{@"name": host, @"theirs": theirs, @"mine": HelixPlayTogether.helixVersion, @"role": @"guest"};
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherVersionMismatch object:info];
            });
        }
        else if ([why isEqualToString:@"declined"]) link.endedBecause = [NSString stringWithFormat:@"%@ declined", host];
        else if ([why isEqualToString:@"full"]) link.endedBecause = [NSString stringWithFormat:@"%@'s session is full", host];
        else if ([why isEqualToString:@"game"]) link.endedBecause = [NSString stringWithFormat:@"%@ is playing %@. Open the same game to join.", host, HPTString(m[@"g"]) ?: @"a different game"];
        else link.endedBecause = [NSString stringWithFormat:@"%@ isn't hosting right now", host];
        [self close:link];
    }
    else if ([t isEqualToString:@"members"]) [self guestGotMembers:m[@"members"]];
    else if ([t isEqualToString:@"end"]) {
        link.endedBecause = [NSString stringWithFormat:@"%@ ended the session", link.label ?: @"The host"];
        [self close:link];
    }
    else if ([t isEqualToString:@"bye"]) { if (!link.endedBecause) link.endedBecause = @"left"; [self close:link]; }
    else if ([t isEqualToString:@"follow"] && link == _hostLink) {
        // The host is opening a game and taking the session with it: Helix opens the same game here, joining.
        NSString *game = HPTString(m[@"g"]) ?: @"a game";
        link.endedBecause = [NSString stringWithFormat:@"%@ is starting %@…", link.label ?: @"The host", game];
        NSDictionary *follow = @{@"b": HPTString(m[@"b"]) ?: @"", @"g": game, @"id": HPTString(m[@"id"]) ?: link.deviceID ?: @"",
                                 @"name": link.label ?: @"the host"};
        HelixPlayTogetherLog(@"%@ is starting %@: following", link.label ?: @"The host", game);
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherFollow object:follow];
        });
    }
    else if ([t isEqualToString:@"ping"]) {
        [self send:link message:@{@"t": @"pong", @"id": m[@"id"] ?: @""}];
        [self tell:[NSString stringWithFormat:@"Ping from %@", link.name ?: link.label ?: @"another player"]];
    }
    else if ([t isEqualToString:@"pong"]) [self gotPong:HPTString(m[@"id"]) datagram:NO];
}

/// On the host (or anyone, for presence): someone said hello.
- (void)hostGotHello:(NSDictionary *)m link:(HPTLink *)link {
    link.deviceID = HPTString(m[@"id"]) ?: @"?";
    link.name = HPTString(m[@"n"]).length ? HPTString(m[@"n"]) : @"Someone";
    link.version = HPTString(m[@"v"]) ?: @"?";
    NSString *want = HPTString(m[@"want"]);
    // Helix in its menus, with a game open beside it on another port: send them to the game.
    // (Even if Helix is hosting too: the game open beside it is what they want to join.)
    uint16_t gamePort = (_tcpPort == HelixPlayPort && !_game.length) ? HPTGamePort() : 0;
    if (gamePort) {
        if (![want isEqualToString:@"presence"]) HelixPlayTogetherLog(@"%@ asked to join: sending them to the game (port %u)", link.name, gamePort);
        [self send:link message:@{@"t": @"moved", @"port": @(gamePort)} then:^{ [self close:link]; }];
        return;
    }
    if (![want isEqualToString:@"presence"])
        HelixPlayTogetherLog(@"%@ asks to join (Helix %@, protocol %@, game %@)", link.name, link.version, HPTString(m[@"p"]) ?: @"?", HPTString(m[@"b"]).length ? HPTString(m[@"b"]) : @"none");
    if ([want isEqualToString:@"presence"]) {
        NSMutableDictionary *p = [[self presence] mutableCopy];
        p[@"t"] = @"presence";
        [self send:link message:p then:^{ [self close:link]; }];
        return;
    }
    NSDictionary *reject = nil;
    if (_role != HPTRoleHost) reject = @{@"t": @"reject", @"why": @"not-hosting"};
    else if (HPTString(m[@"p"]).integerValue != HelixPlayProtocol || ![link.version isEqualToString:HelixPlayTogether.helixVersion]) reject = @{@"t": @"reject", @"why": @"version", @"v": HelixPlayTogether.helixVersion};
    else if (([_hostMode isEqualToString:@"lockstep"] || [_hostMode isEqualToString:@"game"]) && _hostBundle.length && ![HPTString(m[@"b"]) isEqualToString:_hostBundle])
        reject = @{@"t": @"reject", @"why": @"game", @"g": _hostGame ?: @""};
    else if ((NSInteger)_memberList.count >= MAX(2, _hostPlayers)) reject = @{@"t": @"reject", @"why": @"full"};
    if (reject) {
        [self send:link message:reject then:^{ [self close:link]; }];
        if ([reject[@"why"] isEqualToString:@"version"]) {
            HelixPlayTogetherLog(@"%@ tried to join with Helix %@ (this is %@): turned away", link.name, link.version, HelixPlayTogether.helixVersion);
            NSDictionary *info = @{@"name": link.name ?: @"Someone", @"theirs": link.version ?: @"", @"mine": HelixPlayTogether.helixVersion, @"role": @"host"};
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherVersionMismatch object:info];
            });
        }
        return;
    }
    link.requestID = NSUUID.UUID.UUIDString;
    [self send:link message:@{@"t": @"waiting"}];
    HelixPlayRequest *request = [HelixPlayRequest new];
    request.requestID = link.requestID; request.name = link.name; request.helixVersion = link.version;
    [self publish];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherRequest object:request];
    });
}

- (void)acceptRequest:(NSString *)requestID {
    dispatch_async(_q, ^{
        HPTLink *link = [self pending:requestID];
        if (!link || self->_role != HPTRoleHost) return;
        NSInteger player = 1;
        while ([self memberLink:player]) player++;
        if (player >= MAX(2, self->_hostPlayers)) {
            [self send:link message:@{@"t": @"reject", @"why": @"full"} then:^{ [self close:link]; }];
            return;
        }
        link.player = player;
        link.requestID = nil;
        link.token = arc4random() ?: 1;
        [self send:link message:@{
            @"t": @"welcome", @"player": @(player), @"players": @(self->_hostPlayers), @"udp": @(self->_udpPort),
            @"token": @(link.token), @"host": HelixPlayTogether.displayName, @"id": HPTDeviceID(),
            @"g": self->_hostGame ?: @"", @"b": self->_hostBundle ?: @"", @"m": self->_hostMode ?: @"",
        }];
        [self updateMembers];
        [self tell:[NSString stringWithFormat:@"%@ joined", link.name]];
        int joinedPlayer = (int)player;
        NSString *joinedName = [link.name copy] ?: @"Player";
        HPTCallGame(if (cb.playerJoined) cb.playerJoined(joinedPlayer, joinedName.UTF8String, ctx));
        [self advertise];
        [self publish];
    });
}

- (void)declineRequest:(NSString *)requestID {
    dispatch_async(_q, ^{
        HPTLink *link = [self pending:requestID];
        if (!link) return;
        link.requestID = nil;
        [self send:link message:@{@"t": @"reject", @"why": @"declined"} then:^{ [self close:link]; }];
        [self publish];
    });
}

- (HPTLink *)pending:(NSString *)requestID {
    for (HPTLink *l in _links) if ([l.requestID isEqualToString:requestID] && !l.closed) return l;
    return nil;
}

- (HPTLink *)memberLink:(NSInteger)player {
    for (HPTLink *l in _links) if (l.player == player && !l.closed) return l;
    return nil;
}

/// Host: the member list changed; tell everyone.
- (void)updateMembers {
    NSMutableArray *list = [NSMutableArray arrayWithObject:@{@"p": @0, @"n": HelixPlayTogether.displayName}];
    for (HPTLink *l in _links) if (l.player > 0 && !l.closed) [list addObject:@{@"p": @(l.player), @"n": l.name ?: @"Player"}];
    [list sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"p" ascending:YES]]];
    _memberList = list;
    for (HPTLink *l in _links) if (l.player > 0 && !l.closed) [self send:l message:@{@"t": @"members", @"members": list}];
    [self advertise];
}

/// Guest: the host accepted.
- (void)guestWelcomed:(NSDictionary *)m link:(HPTLink *)link {
    if (link != _hostLink) return;
    _me = [m[@"player"] integerValue];
    link.player = 0;
    link.token = (uint32_t)[m[@"token"] unsignedLongLongValue];
    _hostName = HPTString(m[@"host"]) ?: link.label;
    link.label = _hostName;
    if (HPTString(m[@"id"]).length) { link.deviceID = HPTString(m[@"id"]); [HPTMine() setObject:link.deviceID forKey:HPTLastHostKey]; }
    _hostPlayers = [m[@"players"] integerValue];
    _hostGame = HPTString(m[@"g"]).length ? HPTString(m[@"g"]) : nil;
    _hostBundle = HPTString(m[@"b"]).length ? HPTString(m[@"b"]) : nil;
    _hostMode = HPTString(m[@"m"]).length ? HPTString(m[@"m"]) : nil;
    _memberList = @[@{@"p": @0, @"n": _hostName ?: @"Host"}, @{@"p": @(_me), @"n": HelixPlayTogether.displayName}];
    if (link.joinAddress && HPTLooksTailscale(link.joinAddress)) [self remember:link.joinAddress];
    [self tell:[NSString stringWithFormat:@"Joined %@", _hostName ?: @"the session"]];
    [self openGuestDatagrams:link port:[m[@"udp"] unsignedShortValue]];
    int mePlayer = (int)_me;
    HPTCallGame(if (cb.started) cb.started(HelixPlayRoleGuest, mePlayer, ctx));
    [self advertise];
    [self publish];
}

- (void)guestGotMembers:(NSArray *)list {
    if (![list isKindOfClass:NSArray.class] || _role != HPTRoleGuest) return;
    NSMutableSet *before = [NSMutableSet set];
    for (NSDictionary *d in _memberList) [before addObject:d[@"p"]];
    NSMutableSet *after = [NSMutableSet set];
    for (NSDictionary *d in list) if ([d isKindOfClass:NSDictionary.class]) {
        [after addObject:d[@"p"]];
        if (![before containsObject:d[@"p"]] && [d[@"p"] integerValue] != _me) {
            int joinedPlayer = [d[@"p"] intValue];
            NSString *joinedName = HPTString(d[@"n"]) ?: @"Player";
            HPTCallGame(if (cb.playerJoined) cb.playerJoined(joinedPlayer, joinedName.UTF8String, ctx));
        }
    }
    for (NSNumber *p in before) if (![after containsObject:p]) {
        int leftPlayer = p.intValue;
        HPTCallGame(if (cb.playerLeft) cb.playerLeft(leftPlayer, ctx));
    }
    _memberList = list;
    [self publish];
}

// MARK: The data channel (UDP)

/// Guest: open UDP to the host's address (the one the TCP connection reached) and say hello until it answers.
- (void)openGuestDatagrams:(HPTLink *)link port:(uint16_t)port {
    if (!port) return;
    nw_path_t path = nw_connection_copy_current_path(link.tcp);
    nw_endpoint_t remote = path ? nw_path_copy_effective_remote_endpoint(path) : nil;
    nw_endpoint_t endpoint = nil;
    char portText[8];
    snprintf(portText, sizeof portText, "%u", port);
    if (remote && nw_endpoint_get_type(remote) == nw_endpoint_type_address) {
        const struct sockaddr *sa = nw_endpoint_get_address(remote);
        struct sockaddr_storage copy;
        memcpy(&copy, sa, sa->sa_len);
        if (copy.ss_family == AF_INET) ((struct sockaddr_in *)&copy)->sin_port = htons(port);
        else if (copy.ss_family == AF_INET6) ((struct sockaddr_in6 *)&copy)->sin6_port = htons(port);
        endpoint = nw_endpoint_create_address((struct sockaddr *)&copy);
    } else if (remote && nw_endpoint_get_type(remote) == nw_endpoint_type_host) {
        endpoint = nw_endpoint_create_host(nw_endpoint_get_hostname(remote), portText);
    }
    if (!endpoint) return;
    link.udp = nw_connection_create(endpoint, HPTUDPParameters());
    nw_connection_set_queue(link.udp, _q);
    nw_connection_start(link.udp);
    [self refreshRoutes];
    [self receiveGuestDatagrams:link];
    [self udpHello:link tries:0];
}

/// Says hello on UDP until the host answers (packets can be lost), for up to five seconds.
- (void)udpHello:(HPTLink *)link tries:(int)tries {
    if (link.closed || link.udpReady || tries > 20) return;
    [self sendDatagram:link kind:HPTDatagramHello payload:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), _q, ^{ [self udpHello:link tries:tries + 1]; });
}

static BOOL HPTDatagram(NSData *data, uint8_t *kind, uint32_t *token, NSData **payload) {
    if (data.length < 5) return NO;
    const uint8_t *b = data.bytes;
    *kind = b[0];
    *token = (uint32_t)b[1] << 24 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 8 | b[4];
    *payload = [data subdataWithRange:NSMakeRange(5, data.length - 5)];
    return YES;
}

- (void)receiveGuestDatagrams:(HPTLink *)link {
    nw_connection_receive_message(link.udp, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
        if (link.closed) return;
        uint8_t kind; uint32_t token; NSData *payload;
        if (content && HPTDatagram((NSData *)content, &kind, &token, &payload) && token == link.token) {
            if (kind == HPTDatagramHelloAck) { if (!link.udpReady) { link.udpReady = YES; [self refreshRoutes]; [self measureRoundTrips]; } }
            else [self datagram:kind payload:payload link:link];
        }
        if (!error) [self receiveGuestDatagrams:link];
    });
}

/// Host: datagrams from one guest's address. The first is its hello with its token.
- (void)receiveHostDatagrams:(nw_connection_t)connection link:(HPTLink *)bound {
    nw_connection_receive_message(connection, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
        HPTLink *link = bound;
        uint8_t kind; uint32_t token; NSData *payload;
        if (content && HPTDatagram((NSData *)content, &kind, &token, &payload)) {
            if (kind == HPTDatagramHello) {
                for (HPTLink *l in self->_links) if (l.player > 0 && l.token == token && !l.closed) link = l;
                if (link) {
                    if (link.udp && link.udp != connection) nw_connection_cancel(link.udp);
                    link.udp = connection;
                    link.udpReady = YES;
                    [self refreshRoutes];
                    [self sendDatagram:link kind:HPTDatagramHelloAck payload:nil];
                }
            } else if (link && token == link.token && !link.closed) {
                [self datagram:kind payload:payload link:link];
            }
        }
        if (!error && !(link && link.closed)) [self receiveHostDatagrams:connection link:link];
        else nw_connection_cancel(connection);
    });
}

- (void)datagram:(uint8_t)kind payload:(NSData *)payload link:(HPTLink *)link {
    link.lastHeard = CACurrentMediaTime();
    if (kind == HPTDatagramGame) { link.lastGameHeard = link.lastHeard; [self gameBytes:payload from:link datagram:YES]; return; }
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil];
    if (![m isKindOfClass:NSDictionary.class]) return;
    if (kind == HPTDatagramPing) [self sendDatagram:link kind:HPTDatagramPong payload:payload];
    else if (kind == HPTDatagramPong) {
        NSString *pingID = HPTString(m[@"id"]);
        if ([pingID hasPrefix:@"rtt-"]) [self gotRoundTrip:pingID link:link];
        else [self gotPong:pingID datagram:YES];
    }
}

// MARK: Pings

- (void)sendPing {
    dispatch_async(_q, ^{
        NSArray *targets = self->_role == HPTRoleGuest ? (self->_hostLink ? @[self->_hostLink] : @[])
                         : [self->_links filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"player > 0"]];
        if (!targets.count) { [self tell:@"No one to ping yet"]; [self publish]; return; }
        for (HPTLink *link in targets) {
            NSString *tcpID = NSUUID.UUID.UUIDString, *udpID = NSUUID.UUID.UUIDString;
            self->_pings[tcpID] = @(CACurrentMediaTime());
            self->_pings[udpID] = @(CACurrentMediaTime());
            [self send:link message:@{@"t": @"ping", @"id": tcpID, @"text": @"ping"}];
            NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"id": udpID, @"text": @"ping"} options:0 error:nil];
            if (link.udpReady) [self sendDatagram:link kind:HPTDatagramPing payload:json];
        }
        [self publish];
    });
}

/// A player gone quiet (the game was suspended or killed, or the network dropped without the connection closing)
/// is gone. Helix pings every 5 seconds, so a live one is never quiet for 15. One whose game was streaming to us
/// (game datagrams were the last thing heard) is gone after 5: a stream that stops that long isn't coming back,
/// and the other player shouldn't sit looking at a frozen picture.
static double HPTQuietLimit(HPTLink *l) {
    return l.lastGameHeard > 0 && l.lastHeard - l.lastGameHeard < 1 ? 5 : 15;
}

- (void)dropSilentLinks {
    double now = CACurrentMediaTime();
    NSMutableArray<HPTLink *> *quiet = [NSMutableArray array];
    if (_role == HPTRoleHost) { for (HPTLink *l in _links) if (l.player > 0 && l.lastHeard > 0 && now - l.lastHeard > HPTQuietLimit(l)) [quiet addObject:l]; }
    else if (_role == HPTRoleGuest && _me >= 0 && _hostLink.lastHeard > 0 && now - _hostLink.lastHeard > HPTQuietLimit(_hostLink)) [quiet addObject:_hostLink];
    for (HPTLink *l in quiet) {
        l.endedBecause = l == _hostLink ? [NSString stringWithFormat:@"Lost the connection to %@", l.label ?: @"the host"] : @"lost the connection";
        HelixPlayTogetherLog(@"%@ went quiet for %.0f seconds", l.name ?: l.label ?: @"A player", HPTQuietLimit(l));
        [self close:l];
    }
}

/// Quiet data-channel pings to every other player, for HelixPlayRoundTrip. Nothing is shown or logged.
- (void)measureRoundTrips {
    NSArray *targets = _role == HPTRoleGuest ? (_hostLink ? @[_hostLink] : @[])
                     : _role == HPTRoleHost ? [_links filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"player > 0"]] : @[];
    for (HPTLink *link in targets) {
        if (!link.udpReady || link.closed) continue;
        NSString *pingID = [@"rtt-" stringByAppendingString:NSUUID.UUID.UUIDString];
        _pings[pingID] = @(CACurrentMediaTime());
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"id": pingID} options:0 error:nil];
        [self sendDatagram:link kind:HPTDatagramPing payload:json];
    }
    // Lost pings never come back: forget ones older than 10 seconds.
    double now = CACurrentMediaTime();
    for (NSString *pingID in _pings.allKeys) if (now - _pings[pingID].doubleValue > 10) [_pings removeObjectForKey:pingID];
}

- (void)gotRoundTrip:(NSString *)pingID link:(HPTLink *)link {
    NSNumber *sent = _pings[pingID];
    if (!sent) return;
    [_pings removeObjectForKey:pingID];
    double ms = (CACurrentMediaTime() - sent.doubleValue) * 1000;
    // The best recent sample is the network's own delay; the others include time queued behind a busy stream.
    if (!link.rttSamples) link.rttSamples = [NSMutableArray array];
    [link.rttSamples addObject:@(ms)];
    if (link.rttSamples.count > 5) [link.rttSamples removeObjectAtIndex:0];
    link.rtt = [[link.rttSamples valueForKeyPath:@"@min.doubleValue"] doubleValue];
}

- (int)overlayPing {
    if (_role == HPTRoleGuest) return [self roundTripTo:0];
    if (_role != HPTRoleHost) return -1;
    int worst = -1;
    for (HPTLink *l in _links) if (l.player > 0) worst = MAX(worst, [self roundTripTo:l.player]);
    return worst;
}

- (int)roundTripTo:(NSInteger)player {
    HPTLink *link = nil;
    if (_role == HPTRoleGuest) link = player == 0 ? _hostLink : nil;
    else if (_role == HPTRoleHost) for (HPTLink *l in _links) if (l.player == player && player > 0) link = l;
    if (!link || link.closed || link.rtt <= 0) return -1;
    return (int)lround(link.rtt);
}

- (void)gotPong:(NSString *)pingID datagram:(BOOL)datagram {
    NSNumber *sent = pingID ? _pings[pingID] : nil;
    if (!sent) return;
    [_pings removeObjectForKey:pingID];
    NSNumber *ms = @(round((CACurrentMediaTime() - sent.doubleValue) * 1000));
    if (datagram) _dataRTT = ms; else _controlRTT = ms;
    [self tell:[NSString stringWithFormat:@"Pong over %@: %@ ms", datagram ? @"data (UDP)" : @"control (TCP)", ms]];
    [self publish];
}

// MARK: Hosting, joining, leaving

- (void)hostGame:(NSString *)game bundle:(NSString *)bundle mode:(NSString *)mode players:(NSInteger)players {
    dispatch_async(_q, ^{
        if (!self->_started) { [self tell:@"Turn on Play Together in Helix's Settings first"]; [self publish]; return; }
        if (self->_role != HPTRoleNone) [self leaveNow:NO];
        self->_role = HPTRoleHost;
        self->_hostGame = game; self->_hostBundle = bundle; self->_hostMode = mode;
        self->_hostPlayers = MIN(4, MAX(2, players));
        self->_me = 0;
        [self updateMembers];
        [self tell:[NSString stringWithFormat:@"Hosting %@", game ?: @"a Play Together session"]];
        HPTCallGame(if (cb.started) cb.started(HelixPlayRoleHost, 0, ctx));
        [self publish];
    });
}

- (NSString *)lastHostDevice { return HPTString([HPTMine() objectForKey:HPTLastHostKey]); }

- (void)followToGame:(NSString *)bundle name:(NSString *)game {
    dispatch_async(_q, ^{
        if (self->_role != HPTRoleHost) return;
        for (HPTLink *l in self->_links) if (l.player > 0)
            [self send:l message:@{@"t": @"follow", @"b": bundle ?: @"", @"g": game ?: @"", @"id": HPTDeviceID()}];
        HelixPlayTogetherLog(@"Starting %@: guests follow", game);
    });
}

/// Guest: join `deviceID` as soon as it's seen hosting (it may still be opening its game). Gives up after 90 s.
- (void)joinDeviceWhenHosting:(NSString *)deviceID label:(NSString *)label {
    dispatch_async(_q, ^{
        self->_pendingDevice = deviceID;
        self->_pendingLabel = label;
        self->_pendingUntil = CACurrentMediaTime() + 90;
        [self tell:[NSString stringWithFormat:@"Waiting for %@ to host…", label ?: @"the host"]];
        [self tryPendingJoin];
        [self publish];
    });
}

- (void)tryPendingJoin {
    if (!_pendingDevice) return;
    if (_role != HPTRoleNone) { _pendingDevice = nil; return; }
    if (CACurrentMediaTime() > _pendingUntil) {
        NSString *label = _pendingLabel;
        _pendingDevice = nil;
        [self tell:[NSString stringWithFormat:@"%@ didn't start hosting", label ?: @"The host"]];
        HPTCallGame(if (cb.ended) cb.ended(HelixPlayEndedNotJoined, ctx));
        [self publish];
        return;
    }
    NSMutableArray<HelixPlayPeer *> *all = [_nearbyPeers.allValues mutableCopy];
    [all addObjectsFromArray:_tsPeers.allValues];
    for (HelixPlayPeer *peer in all) {
        if (![peer.deviceID isEqualToString:_pendingDevice] || !peer.hosting || !peer.compatible) continue;
        if (_bundle.length && peer.gameBundle.length && ![peer.gameBundle isEqualToString:_bundle]) continue;
        _pendingDevice = nil;
        [self join:peer.address label:peer.name bonjour:!peer.viaTailscale];
        return;
    }
}

- (void)joinPeer:(HelixPlayPeer *)peer {
    // From Helix's menus, joining someone already hosting a game that both sides must run: open that game here,
    // and it joins them from there (as when the host's Helix takes the session into a game).
    BOOL sameGame = [peer.mode isEqualToString:@"game"] || [peer.mode isEqualToString:@"lockstep"];
    __block BOOL inHelix = NO;
    dispatch_sync(_q, ^{ inHelix = !self->_game.length; });
    if (inHelix && peer.hosting && peer.gameBundle.length && sameGame) {
        HelixPlayTogetherLog(@"%@ is hosting %@: opening it to join", peer.name, peer.game ?: peer.gameBundle);
        NSDictionary *follow = @{@"b": peer.gameBundle, @"g": peer.game ?: @"the game", @"id": peer.deviceID ?: @"", @"name": peer.name ?: @"the host"};
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:HelixPlayTogetherFollow object:follow];
        });
        return;
    }
    if (peer.viaTailscale) { [self join:peer.address label:peer.name bonjour:NO]; return; }
    [self join:peer.address label:peer.name bonjour:YES];
}

- (void)joinAddress:(NSString *)address { [self join:address label:nil bonjour:NO]; }

- (void)join:(NSString *)address label:(NSString *)label bonjour:(BOOL)bonjour {
    [self join:address label:label bonjour:bonjour remember:nil];
}

/// `remember`: the address to keep for next time, when `address` is where Helix there sent this device.
- (void)join:(NSString *)address label:(NSString *)label bonjour:(BOOL)bonjour remember:(NSString *)remember {
    dispatch_async(_q, ^{
        if (!self->_started) { [self tell:@"Turn on Play Together in Helix's Settings first"]; [self publish]; return; }
        NSString *host = label;
        nw_endpoint_t endpoint = bonjour ? nw_endpoint_create_bonjour_service(address.UTF8String, HPTService, "local.") : HPTEndpoint(address, label ? NULL : &host);
        if (!endpoint) { [self tell:@"That doesn't look like a name or address"]; [self publish]; return; }
        if (self->_role != HPTRoleNone) [self leaveNow:NO];
        HPTLink *link = [HPTLink new];
        link.label = host ?: address;
        if (!bonjour) link.joinAddress = remember ?: address;
        link.tcp = nw_connection_create(endpoint, HPTTCPParameters());
        self->_hostLink = link;
        self->_role = HPTRoleGuest;
        self->_me = -1;
        self->_memberList = @[];
        [self tell:[NSString stringWithFormat:@"Asking %@ to join…", link.label]];
        [self open:link hello:@"join"];
        // Two minutes for the host to answer.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC), self->_q, ^{
            if (link.closed || self->_me >= 0 || link != self->_hostLink) return;
            link.endedBecause = [NSString stringWithFormat:@"%@ didn't answer", link.label];
            [self close:link];
        });
        [self publish];
    });
}

- (void)leave { dispatch_async(_q, ^{ [self leaveNow:YES]; }); }

- (void)leaveNow:(BOOL)tellGame {
    BOOL wasIn = _me >= 0;
    if (_role == HPTRoleHost) {
        for (HPTLink *l in _links.copy) {
            if (l.player > 0 || l.requestID) [self send:l message:@{@"t": l.player > 0 ? @"end" : @"reject", @"why": @"not-hosting"} then:^{ [self close:l]; }];
        }
    } else if (_role == HPTRoleGuest && _hostLink) {
        // Leaving on purpose: it's no longer the host link, so closing it isn't "lost the connection".
        HPTLink *host = _hostLink;
        _hostLink = nil;
        [self send:host message:@{@"t": @"bye"} then:^{ [self close:host]; }];
    }
    _role = HPTRoleNone;
    _me = -1;
    _memberList = @[];
    _hostGame = nil; _hostBundle = nil; _hostMode = nil; _hostName = nil;
    _controlRTT = nil; _dataRTT = nil;
    if (wasIn && tellGame) HPTCallGame(if (cb.ended) cb.ended(HelixPlayEndedLeft, ctx));
    if (tellGame) [self tell:@"Left Play Together"];
    [self advertise];
    [self publish];
}

// MARK: The game's bytes

/// Game bytes: [from:1][to:1][bytes]. The host delivers what's for it and passes on what's for others.
- (void)gameBytes:(NSData *)payload from:(HPTLink *)link datagram:(BOOL)datagram {
    if (payload.length < 2 || _me < 0) return;
    if (datagram) { _gotData++; _gotDataBytes += payload.length; } else _gotControl++;
    const uint8_t *b = payload.bytes;
    uint8_t from = b[0], to = b[1];
    if (_role == HPTRoleHost) {
        if (from != link.player) return;   // a guest can't speak for someone else
        for (HPTLink *l in _links) {
            if (l == link || l.player <= 0 || l.closed || !(to == HPTEveryone || to == l.player)) continue;
            if (datagram) [self sendDatagram:l kind:HPTDatagramGame payload:payload];
            else [self send:l kind:HPTFrameGame payload:payload then:nil];
        }
        if (!(to == HPTEveryone || to == 0)) return;
    } else if (!(to == HPTEveryone || to == _me)) return;
    int fromPlayer = from;
    HPTCallGame({
        void (*callback)(int, const void *, size_t, void *) = datagram ? cb.receivedData : cb.receivedControl;
        if (callback) callback(fromPlayer, (const uint8_t *)payload.bytes + 2, payload.length - 2, ctx);
    });
}

- (int)sendGame:(NSData *)bytes to:(int)player datagram:(BOOL)datagram {
    if (_me < 0) return -1;
    uint8_t header[2] = { (uint8_t)_me, player < 0 ? HPTEveryone : (uint8_t)player };
    NSMutableData *payload = [NSMutableData dataWithBytes:header length:2];
    [payload appendData:bytes];
    NSArray *targets;
    if (_role == HPTRoleGuest) targets = _hostLink ? @[_hostLink] : @[];
    else if (player < 0) targets = [_links filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"player > 0"]];
    else targets = [self memberLink:player] ? @[[self memberLink:player]] : @[];
    if (!targets.count) return -1;
    if (datagram) { _sentData++; _sentDataBytes += payload.length; } else _sentControl++;
    for (HPTLink *l in targets) {
        if (datagram) [self sendDatagram:l kind:HPTDatagramGame payload:payload];
        else [self send:l kind:HPTFrameGame payload:payload then:nil];
    }
    return 0;
}

- (dispatch_queue_t)queue { return _q; }
- (NSInteger)currentPlayer { return _me; }
- (BOOL)inSession { return _me >= 0; }
- (BOOL)isHost { return _role == HPTRoleHost; }
- (nullable NSString *)hostModeNow { return _role == HPTRoleHost ? _hostMode : (_role == HPTRoleGuest ? _hostMode : nil); }

@end

// MARK: - Games launched from Helix

static NSDictionary *HPTLaunchIntent;

/// Called as a game starts (HelixGameWillStart): shows this device as playing it, and hosts or joins if the
/// player chose Host Play Together or Join in Helix.
void HelixPlayTogetherGameWillStart(NSString *app) {
    if (!HelixPlayTogether.enabled) return;
    HPTLogWhere = app.stringByDeletingPathExtension.lastPathComponent ?: @"game";
    NSDictionary *intent = HPTPref(HelixPlayLaunchKey);
    [HPTMine() removeObjectForKey:HelixPlayLaunchKey];
    [lcSharedDefaults removeObjectForKey:HelixPlayLaunchKey];
    if ([intent isKindOfClass:NSDictionary.class] && [intent[@"app"] isEqual:app]
        && NSDate.date.timeIntervalSince1970 - [intent[@"at"] doubleValue] < 300) HPTLaunchIntent = intent;

    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        static BOOL started;
        if (started) return;
        started = YES;
        NSDictionary *declared = HelixPlayTogetherDeclaration();
        NSString *mode = [declared isKindOfClass:NSDictionary.class] ? HPTString(declared[@"mode"]) : nil;
        NSInteger players = [declared isKindOfClass:NSDictionary.class] ? [declared[@"players"] integerValue] : 0;
        NSString *game = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
        HelixPlayTogether *play = HelixPlayTogether.shared;
        [play startWithGame:game bundle:bundle mode:mode players:players ?: 2];
        NSDictionary *intent = HPTLaunchIntent;
        if ([intent[@"action"] isEqual:@"host"]) [play hostGame:game bundle:bundle mode:mode players:players ?: 2];
        else if ([intent[@"action"] isEqual:@"join"]) {
            NSString *service = HPTString(intent[@"service"]), *address = HPTString(intent[@"address"]);
            NSString *device = HPTString(intent[@"device"]);
            if (device.length) [play joinDeviceWhenHosting:device label:HPTString(intent[@"name"])];
            else if (service.length) [play join:service label:HPTString(intent[@"name"]) bonjour:YES];
            else if (address.length) [play joinAddress:address];
        }
    }];
}

/// Just before the game's main(): its bundle is in place now (it isn't yet in HelixPlayTogetherGameWillStart),
/// so this is where a stream game's declaration and its "Stream to guests (test)" switch can be read.
void HelixPlayTogetherGameReady(void) {
    if (!HelixPlayTogether.enabled) return;
    HelixPlayStreamGameWillStart();   // mode "stream": the capture hooks, before the game sets up its picture and sound
}

/// True when this game was opened to host or join, so the Helix bar shows even if it's off for the game.
BOOL HelixPlayTogetherLaunchedForSession(void) { return HPTLaunchIntent != nil; }

// MARK: - The C API for games

HelixPlayLaunch HelixPlayLaunchIntent(void) {
    NSString *action = HPTString(HPTLaunchIntent[@"action"]);
    if ([action isEqualToString:@"host"]) return HelixPlayLaunchHost;
    if ([action isEqualToString:@"join"]) return HelixPlayLaunchJoin;
    return HelixPlayLaunchNone;
}

int HelixPlayAvailable(void) { return HelixPlayTogether.enabled ? HELIX_PLAY_API_VERSION : 0; }

void HelixPlayRegister(const HelixPlayCallbacks *callbacks, void *context) {
    HelixPlayTogether *play = HelixPlayTogether.shared;
    dispatch_async([play queue], ^{
        if (callbacks) HPTCallbacks = *callbacks; else memset(&HPTCallbacks, 0, sizeof HPTCallbacks);
        HPTCallbackContext = context;
        HPTRegistered = callbacks != NULL;
        if ([play inSession]) {
            HelixPlayRole role = [play isHost] ? HelixPlayRoleHost : HelixPlayRoleGuest;
            int mePlayer = (int)[play currentPlayer];
            HPTCallGame(if (cb.started) cb.started(role, mePlayer, ctx));
        }
    });
}

/// Runs on Helix's network queue, directly when already on it (a game calling from inside a callback).
static void HPTOnQueue(dispatch_block_t block) {
    if (dispatch_get_specific(HPTQueueKey) == HPTQueueKey) block();
    else dispatch_sync([HelixPlayTogether.shared queue], block);
}

int HelixPlayTogetherOverlayPing(void) {
    if (!HelixPlayTogether.enabled) return -1;
    __block int ms = -1;
    HPTOnQueue(^{ ms = [HelixPlayTogether.shared overlayPing]; });
    return ms;
}

int HelixPlayRoundTrip(int player) {
    __block int ms = -1;
    HPTOnQueue(^{ ms = [HelixPlayTogether.shared roundTripTo:player]; });
    return ms;
}

int HelixPlayCurrentPlayer(void) {
    __block NSInteger player;
    HPTOnQueue(^{ player = [HelixPlayTogether.shared currentPlayer]; });
    return (int)player;
}

static int HPTSend(int toPlayer, const void *bytes, size_t length, BOOL datagram) {
    if (!bytes || length > (datagram ? 65000 : (1u << 20))) return -1;
    HelixPlayTogether *play = HelixPlayTogether.shared;
    if (datagram) return [play sendGameNow:bytes length:length to:toPlayer];
    NSData *data = [NSData dataWithBytes:bytes length:length];
    __block int result = -1;
    HPTOnQueue(^{ result = [play sendGame:data to:toPlayer datagram:datagram]; });
    return result;
}

int HelixPlaySendControl(int toPlayer, const void *bytes, size_t length) { return HPTSend(toPlayer, bytes, length, NO); }
int HelixPlaySendData(int toPlayer, const void *bytes, size_t length) { return HPTSend(toPlayer, bytes, length, YES); }
void HelixPlayLeave(void) { [HelixPlayTogether.shared leave]; }

// Stream games: HelixPlayStream.mm.

NSDictionary *HelixPlayTogetherDeclaration(void) {
    NSDictionary *declared = [NSBundle.mainBundle objectForInfoDictionaryKey:@"HelixPlayTogether"];
    if (![declared isKindOfClass:NSDictionary.class]) declared = nil;
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSArray *tests = HPTPref(HelixPlayStreamTestKey);
    if (bundle && [tests isKindOfClass:NSArray.class] && [tests containsObject:bundle]) {
        NSInteger players = [declared[@"players"] integerValue];
        return @{@"mode": @"stream", @"players": @(players >= 2 ? MIN(players, 4) : 2)};
    }
    return declared;
}

void HelixPlayRegisterStream(const void *raw, void *context) {
    const HelixPlayCallbacks *callbacks = (const HelixPlayCallbacks *)raw;
    HelixPlayTogether *play = HelixPlayTogether.shared;
    dispatch_async([play queue], ^{
        if (callbacks) HPTStreamCallbacks = *callbacks; else memset(&HPTStreamCallbacks, 0, sizeof HPTStreamCallbacks);
        HPTStreamContext = context;
        HPTStreamRegistered = callbacks != NULL;
    });
}

NSString *HelixPlayTogetherHostMode(void) {
    __block NSString *mode;
    HPTOnQueue(^{ mode = [HelixPlayTogether.shared hostModeNow]; });
    return mode;
}

BOOL HelixPlayTogetherInHelix(void) { return [HPTLogWhere isEqualToString:@"Helix"]; }
