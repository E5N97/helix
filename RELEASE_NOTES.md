## Helix 1.3.1

A tidier Library, a repair tool for broken installs, and a safer way to add apps.

### New

- **Apps sort themselves into groups.** Helix puts apps into Emulators, Games, Media, Tools or Social on its own, using
  each app's category, the engine it's built with, controller support and its name. A group appears once it holds two
  or more apps. Long-press an app and choose **Collection** to move it, make your own group, or set it back to
  **Automatic**. Turn automatic sorting off in Settings.
- **Every app appears once.** The Library shows Running, then Favourites, then your groups, then Other. An app is
  never repeated in a second shelf, and the Recent shelf is gone (it only repeated the others).
- **Collapsible shelves.** Tap a shelf's header to fold it away. Helix remembers which ones you collapsed.
- **Library repair.** Settings → Library repair finds damaged installs, data left behind by apps you uninstalled, and
  temporary files, shows how much space each takes, and cleans them up in one tap. Helix asks before deleting saves.
- **IPAs are checked before they install.** An encrypted App Store IPA, one with no code for this device, or one that
  needs a newer iOS is stopped with a plain explanation instead of installing and failing.
- **To Install folder.** Put IPAs in Helix's **To Install** folder (Files app or AirDrop) and they install the next
  time you open Helix. One that fails moves to a **Failed** folder so it isn't retried.
- **Uninstall from the long-press menu.** It used to be only at the bottom of an app's card.

### Fixed

- The Library banner no longer overlaps the app artwork.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.3

Helix is easier to look after: it keeps your saves safe, recovers from bad launches, and gets you started in three steps.

### New

- **Get started guide.** The first time you open Helix, a three-step card walks you through importing your SideStore
  certificate, installing StikDebug (optional) and adding your first app. It's always in Settings as **Setup guide**.
- **Backups browser.** Settings → Backups lists every backup by app with its size and date. Share or delete any of
  them, or delete them all. Helix keeps the latest **2** per app by default (change it from 1 to 10).
- **Add files to an app.** On an app's card, **Add files…** copies files, folders or ZIPs into its Documents folder:
  game data, ROMs, saves.
- **Save profiles.** **New save profile…** gives an app a second set of saves, empty or copied from the current one,
  and switches to it.
- **Safe mode and a crash-loop breaker.** If an app fails to open twice in a row, Helix offers to start it in safe mode:
  its own tweaks and JIT are switched off for that launch, and your settings come back afterwards. You can also
  choose **Launch in safe mode** yourself from the card.
- **Launch stats.** Each app's card shows how many times it was opened, how many launches failed and, for multitask
  windows, how long it takes to start.
- **Share report.** Setup and health can export the redacted diagnostics and your last 30 launches as a text file to
  attach to a GitHub issue. Your team ID, device ID and Apple ID are left out.
- **Memory headroom.** Device and memory shows how much memory Helix can still use, with plain advice when it's
  getting low.
- **Refresh helper.** When Helix is about to expire, Settings has an **Open SideStore** button, and the warning
  reminds you that refreshing needs SideStore's VPN or the same Wi-Fi as your computer.

### Fixed

- The "Setup and health" label in Settings no longer disappears.
- An "app bundle not found" error now explains itself instead of showing a raw message.

### Installing

In SideStore, choose **Keep App Extensions (Use Main Profile)** when asked. Helix then costs only **one App ID**.
The other options register an App ID for every extension.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**). Your apps, data and certificate stay.

---

### Helix 1.2

Helix now checks itself. It tells you when something is wrong, in plain English, and shows you the button that fixes it.

### New

- **Setup and health.** On launch (and whenever you come back to Helix) it checks the shared app group, your
  SideStore certificate, the multitask helper, StikDebug and Helix's own signing. Anything broken shows as a banner
  on the Library with a one-tap fix, and the setup card opens by itself the first time something is wrong. Helix also
  moves a certificate imported by an older build to where multitasking can read it.
- **Launch log, in plain English.** Each app has a launch log (its card, **Launch log**). Known failures are
  explained instead of shown as raw errors, for example "JIT-less mode isn't set up", with a button that fixes it. Problems
  are caught before the app starts.
- **Copy diagnostics.** One tap copies your iOS version, device model, Helix version and build, entitlements,
  certificate state and recent launches. Your team ID, device ID and Apple ID are left out, so it is safe to paste
  into a bug report.
- **Device and memory.** RAM, memory available to Helix right now, temperature, battery, Low Power Mode, and whether
  the increased-memory entitlements were granted to this install.
- **Signing watcher.** Settings shows how many days this install of Helix has left, and can remind you a day and a few
  hours before it expires.
- **Cover art.** Pick your own picture for any app from Photos; it replaces the icon across the Library.
- **Collections.** Put apps into named shelves (Emulators, Ports, Tools) that appear above **All apps**.
- **iPad.** Bigger tiles and hero, **Cmd+F** search, **Cmd+,** Settings, **Cmd+1** Library, and you can drop IPA
  files straight onto the Library to install them.

### Fixed

- The Tweaks card's title is no longer cut off at the left edge.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**). Your apps, data and certificate stay.

---

### Helix 1.1.1

A small update to 1.1: a few interface fixes, and the version number in the app is now always correct.

### Changed

- **Tweaks is a card.** Settings → Tweaks slides in over Settings like Storage, Data and the others, and keeps its **+**
  button for adding and importing tweaks.
- **About shows the real version and build**, for example "Version 1.1.1 (915)". The version comes from the release
  tag and the build number counts commits, so it can never be out of date. (It used to be typed in by hand.)
- **Cards reach the right edge of the screen.** In Cover Flow (landscape) the app card and the other cards now run
  all the way to the edge, with the header art edge to edge and the text kept clear of the notch.

### Fixed

- The build step that writes the version into the app ran before Xcode created the app's `Info.plist`, so its work
  was overwritten. It now runs after, and the build line at the bottom of Settings no longer reads "(null)".

### Under the hood

- Releases are built from a version tag by the GitHub workflow, which checks that the entitlements are embedded and
  that nothing personal is inside before publishing (see `docs/RELEASING.md`).

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**). Your apps, data and certificate stay.

---

### Helix 1.1

A patch release. **If you installed 1.0, update to this one**: the 1.0 IPA was missing the permissions JIT-less mode
and multitasking depend on.

### Fixed

- **Multitask mode and the SideStore certificate.** The 1.0 IPA had no entitlements embedded, so Helix had no shared
  app group: the certificate you imported was stored where only the main app could read it, and the multitask
  helper reported "JIT-less mode is required" even though the certificate was valid. 1.1 is signed with the
  project's own ad-hoc signing, which embeds the shared app group, `get-task-allow`, the keychain groups and the
  helper's entitlements. SideStore keeps them when it re-signs with your Apple ID.
- **JIT-Less Mode Diagnose** now correctly shows **App Group Accessible: Yes**, and opens as a card in the Helix
  style.

### Changed

- Release builds keep the project's signing settings instead of turning signing off. The GitHub workflow, the
  README's build steps and the release IPA all do this now.
- The workflow builds on version tags and manual runs only.
- Settings → About shows version 1.1.

### Updating from 1.0

1. Install `Helix.ipa` over the old one in SideStore (**My Apps → +**).
2. Open **Settings → JIT-Less → Import Certificate from SideStore** and import again: the old copy was saved in the
   wrong place.
3. Open **JIT-Less Mode Diagnose**: **App Group Accessible** should say **Yes**.

Your apps and their data stay.

---

### Helix 1.0 (first release)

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
