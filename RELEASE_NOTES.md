## Helix 1.0

The first release. An unsigned `Helix.ipa` for **iOS and iPadOS 27 and later**, to install with SideStore. It
contains no apps or games.

### What's in it

- **Console-style Library**: hero art that follows your selection, shelves (Favourites, Running, Recent, All
  apps), Cover Flow in landscape, search and sort.
- **App cards**: size on disk, data and cache, launch count, last played and install date, with Play, favourites,
  Clear cache and Open data folder.
- **Launch profiles**: Standard, Game and Emulator (JIT) built in; save your own.
- **Hands-off JIT** through StikDebug: Helix hands over, then starts the app when you are back. Script per app:
  Universal, Legacy, your own imported file, or none.
- **Controller navigation** with Xbox/PlayStation and Nintendo layouts.
- **Add to Home Screen** for any app or game, with an Original, Light or Dark icon.
- **Back up and restore** an app's data, plus an **automatic backup before an update** (newest three kept).
- **Install several IPAs at once** with a running count.
- **Storage overview** at the top of Settings, with a per-app breakdown.
- **Settings in the Helix style**: Storage, Data, the JIT-less check and Multitask as cards; rarely used options
  under Advanced.
- The host app is flagged as a game and allowed to run at 120 Hz.
- All of LiveContainer's runtime: data containers, JIT-less mode with a SideStore certificate, multitasking,
  tweaks, locked and hidden apps.

### Install

1. Download `Helix.ipa` below and add it in SideStore (**My Apps → +**).
2. In Helix: **Settings → JIT-Less → Import Certificate from SideStore**.
3. Tap **+** to install your apps, then **Play**.

### Known limits

- Controller layouts move around Helix only. Inside an app, the app handles the controller.
- Home Screen icons use Apple's profile install (Settings → General → VPN & Device Management).
- Whether iOS turns on Game Mode for the apps inside Helix is up to iOS.

Helix is built on [LiveContainer](https://github.com/LiveContainer/LiveContainer) (AGPL-3.0).
