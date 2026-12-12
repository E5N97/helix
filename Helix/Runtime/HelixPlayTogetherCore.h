//
//  HelixPlayTogetherCore.h
//  Helix
//
//  Play Together's networking, shared by Helix itself (Swift, through the bridging header) and by games
//  running from Helix (the Helix bar and HelixPlayTogether.h). Network.framework only, so it works the same
//  in Helix's process, a full-screen game and a game in a Helix window.
//
//  Off until switched on in Settings → Play Together: nothing is advertised or browsed before then, so the
//  Local Network prompt only appears once the player turns it on.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const HelixPlayTogetherChanged;
/// A guest asked to join (object: the HelixPlayRequest). Posted on the main queue.
extern NSNotificationName const HelixPlayTogetherRequest;
/// Something to tell the player (object: NSString). Posted on the main queue.
extern NSNotificationName const HelixPlayTogetherMessage;
/// Guest: the host is opening a game and taking the session with it (object: {b: bundle, g: game, id: host device, name}).
extern NSNotificationName const HelixPlayTogetherFollow;
/// Host: a player left or dropped (object: {name, why, player}). Posted on the main queue.
extern NSNotificationName const HelixPlayTogetherPlayerLeft;
/// Guest, while playing: the host ended the session or the connection to it was lost. Object: {name, title}.
extern NSNotificationName const HelixPlayTogetherHostGone;
/// Host or guest: a join failed because the two Helix builds differ (object: {name, theirs, mine, role: host|guest}).
/// Posted on the main queue; show HelixPlayVersionMessage() in a pop-up.
extern NSNotificationName const HelixPlayTogetherVersionMismatch;
/// "Sam is on Helix 2.0.19 (build 1117) and you're on Helix 2.0.20 (build 1101). …"
extern NSString *HelixPlayVersionMessage(NSString *name, NSString *theirs, NSString *mine);

extern NSString *const HelixPlayEnabledKey;     // helix.playTogether.enabled
extern NSString *const HelixPlayStreamTestKey;  // helix.playTogether.streamTest: bundle IDs Helix streams as a test
extern NSString *const HelixPlayNameKey;        // helix.playTogether.name
extern NSString *const HelixPlayLaunchKey;      // helix.playTogether.launch: host or join when a game opens
extern const uint16_t HelixPlayPort;            // 47823, TCP and UDP
extern const NSInteger HelixPlayProtocol;       // bumped when Helixes can't talk to each other any more

typedef NS_ENUM(NSInteger, HelixPlayState) {
    HelixPlayStateOff,        // switched off
    HelixPlayStateIdle,       // on, not in a session
    HelixPlayStateHosting,
    HelixPlayStateJoining,    // waiting for the host to accept
    HelixPlayStateJoined,
};

/// Another device running Helix with Play Together on.
@interface HelixPlayPeer : NSObject
@property (readonly, copy) NSString *peerID;        // stable while it's listed
@property (readonly, copy) NSString *deviceID;
@property (readonly, copy) NSString *name;
@property (readonly, copy) NSString *helixVersion;
@property (readonly) NSInteger protocolVersion;
@property (readonly, copy, nullable) NSString *game;          // what it's playing, nil when in Helix
@property (readonly, copy, nullable) NSString *gameBundle;
@property (readonly, copy, nullable) NSString *mode;          // "lockstep" or "stream" when the game supports it
@property (readonly) BOOL hosting;
@property (readonly) NSInteger players;                       // seats in its session
@property (readonly) NSInteger joined;                        // players in it now, host included
@property (readonly) BOOL viaTailscale;
/// Where to connect: a Bonjour service name (nearby) or host:port (Tailscale or typed).
@property (readonly, copy) NSString *address;
@property (readonly) BOOL compatible;                         // same Play Together protocol as this Helix
@end

@interface HelixPlayMember : NSObject
@property (readonly) NSInteger player;     // 0 is the host
@property (readonly, copy) NSString *name;
@property (readonly) BOOL isMe;
@end

@interface HelixPlayRequest : NSObject
@property (readonly, copy) NSString *requestID;
@property (readonly, copy) NSString *name;
@property (readonly, copy) NSString *helixVersion;
@end

@interface HelixPlayTogether : NSObject

+ (instancetype)shared;

/// Switched on in Settings.
@property (class, readonly) BOOL enabled;
/// This Helix's version and build ("2.0.20 (build 1101)"): both must match to play together. And the name others see.
@property (class, readonly) NSString *helixVersion;
@property (class, readonly) NSString *displayName;

/// Starts advertising and browsing (if switched on). `game` is what's being played, nil in Helix.
- (void)startWithGame:(nullable NSString *)game bundle:(nullable NSString *)bundle mode:(nullable NSString *)mode players:(NSInteger)players;
/// Stops everything and leaves any session.
- (void)stop;
/// Picks up a changed name or setting.
- (void)refresh;

// Everything below is read on the main queue; HelixPlayTogetherChanged says when it changed.
@property (readonly) HelixPlayState state;
@property (readonly) NSArray<HelixPlayPeer *> *nearby;
@property (readonly) NSArray<HelixPlayPeer *> *tailscalePeers;
@property (readonly) BOOL tailscaleConnected;
@property (readonly, copy, nullable) NSString *tailscaleAddress;   // this device's 100.x address
@property (readonly, copy, nullable) NSString *tailscaleName;      // its MagicDNS name, when it resolves
@property (readonly) uint16_t port;                                // where this Helix listens (0 when not)
@property (readonly, copy, nullable) NSString *sessionName;
@property (readonly) NSArray<HelixPlayMember *> *members;
@property (readonly) NSArray<HelixPlayRequest *> *requests;
@property (readonly, copy, nullable) NSString *status;              // last thing that happened, in words
@property (readonly, nullable) NSNumber *controlPing;               // round trip in ms
@property (readonly, nullable) NSNumber *dataPing;
@property (readonly, copy, nullable) NSString *sessionGame;         // the game being hosted or joined
@property (readonly, copy, nullable) NSString *sessionMode;

- (void)hostGame:(nullable NSString *)game bundle:(nullable NSString *)bundle mode:(nullable NSString *)mode players:(NSInteger)players;
- (void)joinPeer:(HelixPlayPeer *)peer;
/// "name", "name:port", "100.x.y.z", "[fd7a::1]:47823".
- (void)joinAddress:(NSString *)address;
- (void)acceptRequest:(NSString *)requestID;
- (void)declineRequest:(NSString *)requestID;
- (void)leave;
/// Sends "ping" with the time over both channels; the answers set controlPing and dataPing.
- (void)sendPing;
/// Tailscale addresses to look for Helix on (ones joined before are added automatically).
- (void)forgetTailscaleAddress:(NSString *)address;
/// Host, in Helix, about to open a game: tells guests so their Helix opens it too, joining.
- (void)followToGame:(NSString *)bundle name:(NSString *)game;
/// The device ID of the last host this device joined, if any.
@property (readonly, copy, nullable) NSString *lastHostDevice;
/// Joins `deviceID` once it's seen hosting (up to 90 seconds).
- (void)joinDeviceWhenHosting:(NSString *)deviceID label:(nullable NSString *)label;

@end

/// Called as a game launched from Helix starts: shows this device as playing it, and hosts or joins when the
/// player chose Host Play Together or Join in Helix (HelixPlayLaunchKey).
FOUNDATION_EXPORT void HelixPlayTogetherGameWillStart(NSString *app);
/// The Play Together log (Settings → Play Together → Share log). Also goes to the system log.
FOUNDATION_EXPORT void HelixPlayTogetherLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// The same, for Swift (which can't call a variadic C function).
FOUNDATION_EXPORT void HelixPlayTogetherLogLine(NSString *line);
FOUNDATION_EXPORT NSString *HelixPlayTogetherLogText(void);
FOUNDATION_EXPORT void HelixPlayTogetherClearLog(void);

/// For the frame rate overlay: the data channel's round trip in a Play Together session, in ms (the slowest
/// guest's when hosting). -1 when not in a session, or it isn't measured yet.
FOUNDATION_EXPORT int HelixPlayTogetherOverlayPing(void);

/// True when this game was opened to host or join, so the Helix bar shows even if it's off for the game.
FOUNDATION_EXPORT BOOL HelixPlayTogetherLaunchedForSession(void);

// MARK: Stream mode (HelixPlayStream.mm)

/// The host's declared mode ("game", "lockstep", "stream"), while in a session; nil otherwise.
FOUNDATION_EXPORT NSString *_Nullable HelixPlayTogetherHostMode(void);
/// True in Helix's own process, false in a game.
FOUNDATION_EXPORT BOOL HelixPlayTogetherInHelix(void);
/// Helix's stream: a second set of callbacks that gets every event the game's do.
FOUNDATION_EXPORT void HelixPlayRegisterStream(const void *_Nullable callbacks, void *_Nullable context);
FOUNDATION_EXPORT void HelixPlayStreamAttach(void);
FOUNDATION_EXPORT void HelixPlayStreamGameWillStart(void);
/// The guest viewer is up (Helix's own process).
FOUNDATION_EXPORT BOOL HelixPlayStreamViewerShowing(void);
/// This game's Play Together declaration ({mode, players}) from its Info.plist, or {mode: "stream"} when its
/// "Stream to guests (test)" switch is on in Helix. Nil when it has none. For the game's own process.
FOUNDATION_EXPORT NSDictionary *_Nullable HelixPlayTogetherDeclaration(void);
/// Just before the game's main(), once its bundle is in place: stream mode's capture hooks.
FOUNDATION_EXPORT void HelixPlayTogetherGameReady(void);

NS_ASSUME_NONNULL_END
