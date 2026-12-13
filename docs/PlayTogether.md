# Play Together for game developers

Play Together lets people play your game together, on one Wi-Fi or over the internet with
[Tailscale](https://tailscale.com). Helix finds the other players, handles hosting, joining and
Accept/Decline, and moves the picture, sound and controllers.

There are three levels. Start at Level 0: most games never need more.

| Level | What you write | What players get |
|---|---|---|
| **0. Stream** | One Info.plist key | The host's game streams to guests, who don't need the game. Their controllers come back as extra controllers. |
| **1. Stream with hooks** | A few optional calls | The same, with control over what guests see and hear, and when. |
| **2. Your own netcode** | Your sync code over Helix's channels | Every player runs the game. Helix gives you a reliable channel and a fast one. |

Everything is in one header, [`Helix/Runtime/HelixPlayTogether.h`](../Helix/Runtime/HelixPlayTogether.h).
Copy it into your project. You don't link against anything: the functions live in Helix, and your
game finds them with `dlsym` at run time, so the same build also runs outside Helix.

A working sample is in [`samples/PlayTogetherStream`](../samples/PlayTogetherStream).

---

## Level 0: stream mode (no code)

### 1. Add the key

In your app's `Info.plist`:

```xml
<key>HelixPlayTogether</key>
<dict>
    <key>mode</key>    <string>stream</string>
    <key>players</key> <integer>2</integer>   <!-- 2 to 4, including the host -->
</dict>
```

### 2. What Helix does

On the host, while guests are connected:

- **Picture.** Helix captures each frame your game presents to a `CAMetalLayer`, scales it to 720p on
  the GPU, and encodes it as HEVC (H.264 where HEVC has no low-latency mode). Black bars around the
  picture are cropped before encoding. The bitrate follows each guest's connection.
- **Sound.** Helix taps your game's output: a RemoteIO render callback or AudioQueue buffers. It
  sends it as AAC-ELD at 96 kbps, kept in step with the picture on the guest's side.
- **Controllers.** Each guest's controller appears in your game as a new `GCController`:
  - `playerIndex` is set to the guest's slot: player 2 is `GCControllerPlayerIndex2`, and so on.
  - `vendorName` is `Helix Player N` (player 2 is `Helix Player 2`).
  - It has the extended gamepad profile: sticks, triggers, shoulders, face buttons, D-pad, Menu
    and Options.

Guests watch in Helix's own viewer. They never open your game.

### 3. Seat players correctly

This is the only thing most games get wrong. **Don't hand out seats in the order controllers
connect.** If the host plays on touch, or connects a controller late, the first guest's pad would
take player 1's seat.

Seat a controller by its number instead:

```objc
// GameController
NSInteger seat = controller.playerIndex;          // GCControllerPlayerIndex1 = 0, ...
if (seat == GCControllerPlayerIndexUnset) seat = 0; // the host's own pad
```

```c
// SDL3 (Helix keeps the index SDL reads, so this works with no Helix code)
int seat = SDL_GetGamepadPlayerIndex(gamepad);
```

If your game matches controllers by name, use the name instead. The joystick name is
`Helix Player N`. In SDL3, read the device's own name with `SDL_GetJoystickNameForID`, not the
mapping's name:

```c
int n = 0;
const char *name = SDL_GetJoystickNameForID(id);
if (name && sscanf(name, "Helix Player %d", &n) == 1) seat = n - 1;  // a guest: seat by number
```

That's how the Tekken 3 port does it.

### 4. Try it before you ship

You don't need a build with the key to test. In Helix, open your game's settings → **Play
Together (Beta)** → **Stream to guests (test)**. Helix then streams it as if it declared
`mode = stream`.

To play:
1. Both devices turn on **Settings → Play Together (Beta)**.
2. The host holds the game in the Library and chooses **Host Play Together**, or starts hosting
   from the Helix bar in the game.
3. The guest sees the host under **Nearby** (same Wi-Fi) or **Tailscale** in the Library and taps
   **Join**.
4. The host taps **Accept**.

---

## Level 1: optional calls

Use these only if Level 0 isn't enough. Look each one up with `dlsym` and treat a missing symbol
as "not running in Helix":

```objc
#include <dlfcn.h>
#include "HelixPlayTogether.h"

static int (*helixAvailable)(void);
static int (*helixControllerPlayer)(const void *);
static void (*helixStreamStop)(void);
static int (*helixStreamStart)(const HelixPlayStreamOptions *);

static void LoadHelix(void) {
    helixAvailable        = dlsym(RTLD_DEFAULT, "HelixPlayAvailable");
    helixControllerPlayer = dlsym(RTLD_DEFAULT, "HelixPlayStreamControllerPlayer");
    helixStreamStop       = dlsym(RTLD_DEFAULT, "HelixPlayStreamStop");
    helixStreamStart      = dlsym(RTLD_DEFAULT, "HelixPlayStreamStart");
}

// In Helix, with Play Together on: helixAvailable && helixAvailable() >= 3
```

| Call | Use it to |
|---|---|
| `HelixPlaySubmitVideo(commandBuffer, texture)` | Hand Helix your clean picture each frame, before overlays guests shouldn't see (debug text, the host's touch controls). Pass an `id<MTLCommandBuffer>` and `id<MTLTexture>`, bridged. Call it before presenting. Helix copies it on the GPU inside your command buffer. The first call turns off automatic picture capture. |
| `HelixPlaySubmitAudio(samples, frames, channels, rate)` | Hand Helix your final mix as interleaved float, if your sound doesn't go through RemoteIO or AudioQueue. The first call turns off automatic sound capture. |
| `HelixPlayStreamStop()` | Pause the stream, for example on a screen guests shouldn't see. Guests see "The host paused the stream". |
| `HelixPlayStreamStart(NULL)` | Resume after a stop. You don't need it at first: streaming starts by itself when a guest joins. |
| `HelixPlayStreamControllerPlayer(controller)` | Ask which player a `GCController` belongs to: 1–3 for a guest's controller, -1 for anything else. |
| `HelixPlaySetDropPolicy(0)` | What happens when a guest drops. 0, the default, disconnects their controller. Other values are reserved. |

Each returns -1 (or does nothing) when the game isn't a stream game, so you can call them
unconditionally.

---

## Level 2: your own netcode

Use mode `game` or `lockstep` when every player runs the game: lockstep games, or games with their
own sync. Helix opens the game on the guest's side when they join, and gives you two channels:

- **Control** (TCP): reliable and in order, up to 1 MB per message. Use it for setup, chat and
  anything that must arrive.
- **Data** (UDP): fast, but messages may be lost or arrive out of order. Keep each under 1,200
  bytes. Use it for inputs and positions.

```objc
static void started(HelixPlayRole role, int player, void *ctx) { /* player 0 is the host */ }
static void receivedData(int from, const void *bytes, size_t len, void *ctx) { /* ... */ }
static void ended(HelixPlayEndReason reason, void *ctx) { /* back to the menu */ }

HelixPlayCallbacks callbacks = { .started = started, .receivedData = receivedData, .ended = ended };
void (*reg)(const HelixPlayCallbacks *, void *) = dlsym(RTLD_DEFAULT, "HelixPlayRegister");
if (reg) reg(&callbacks, NULL);
```

- `HelixPlayLaunchIntent()` tells you at startup whether the game was opened to host or to join,
  before any callback.
- `HelixPlaySendControl` and `HelixPlaySendData` take a player number, or `HELIX_PLAY_EVERYONE`.
  They never block.
- `HelixPlayRoundTrip(player)` gives the measured round trip in ms, or -1 while it isn't known yet.
- Callbacks arrive one at a time, in order, on a queue of Helix's own. That isn't the main thread.

---

## Troubleshooting

**The guest's controller drives player 1.** Your game seats controllers in connect order. See
"Seat players correctly" above.

**Guests see a black screen.** Your game doesn't present through a `CAMetalLayer` (OpenGL ES, for
example). Use `HelixPlaySubmitVideo` with a Metal texture of your frame.

**Guests hear nothing.** Your sound bypasses RemoteIO and AudioQueue. Use `HelixPlaySubmitAudio`.

**Logs.** Settings → Play Together (Beta) has **Share log**. While streaming, the host logs stream
stats every 5 seconds: frames, packets lost, bitrate, picture delay and sound buffer.

**Version check.** `HelixPlayAvailable()` returns the API version Helix provides (3 for everything
on this page), or 0 when the player has Play Together turned off.
