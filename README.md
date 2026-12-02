# Helix

A console-style home for the iOS apps and games you run on your iPhone and iPad. Helix runs other iOS apps inside
itself, and gives them a library that feels like a games console: big art, shelves, Cover Flow, a controller that
works, and a card for every app with its storage, play history, launch options and backups.

It is built on [**LiveContainer**](https://github.com/LiveContainer/LiveContainer), whose runtime does the hard
part: running an app inside another app, with its own data. Helix keeps that runtime and replaces the interface and
the way you set things up, for iOS and iPadOS 27 and later.

**[Download the latest release](https://github.com/EhsanWaheed/helix/releases/latest)** (`Helix.ipa`). The IPA
contains **no apps and no games**: you install your own.

An independent project, not affiliated with or endorsed by the LiveContainer team, Apple, or anyone whose apps you
run in it.

> [!NOTE]
> **Notice 🔒 Your data stays on your device**
>
> Helix does not collect, store or send any personal data or sensitive information. It has no accounts, analytics,
> tracking or ads, and no server of its own. The apps you install, their data, keychain items and logins stay on
> your device, inside Helix's own storage.
>
> Helix only goes online to download what you ask for (an IPA link or an app source you add) and, for built-in
> JIT, Apple's Developer Disk Image from GitHub. JIT itself talks only to your own device over LocalDevVPN, and
> your pairing file never leaves it.
>
> Helix is a fork of LiveContainer under the AGPL-3.0 licence, and every release is built from this repository's
> source by GitHub Actions, with a check that nothing personal is inside the IPA. Only install Helix from this
> page's [Releases](https://github.com/EhsanWaheed/helix/releases/latest).

<p align="center">
  <img src="docs/screenshots/coverflow.jpg" width="96%" alt="Cover Flow on iPhone: games as cartridges, with the Backbone shown as connected">
</p>
<p align="center">
  <img src="docs/screenshots/ipad-library.jpg" width="48%" alt="The Library on iPad">
  <img src="docs/screenshots/multitasking.jpg" width="48%" alt="Two games in Helix windows, with the dock">
</p>
<p align="center">
  <img src="docs/screenshots/settings-controller.jpg" width="48%" alt="Settings driven with a controller, with button hints">
  <img src="docs/screenshots/controller-test.jpg" width="48%" alt="The controller test, drawing the connected Backbone">
</p>
<p align="center">
  <img src="docs/screenshots/library.png" width="30%" alt="The Library in portrait: hero, shelves and favourites">
  <img src="docs/screenshots/card.png" width="30%" alt="An app's card: storage, launch profile, options">
  <img src="docs/screenshots/settings.png" width="30%" alt="Settings, in the same style">
</p>

## New in 2.0

- **Games as cartridges.** Cover Flow and the portrait shelves show every game as a cartridge, tinted from its art;
  pressing Play drops it into the slot with a haptic click.
- **Helix windows.** Run games in floating windows over Helix, several at once, with full screen, minimise and a dock
  you can drag, shrink with a double tap, and stand up on either edge. Pick **Open in** per game: Full screen,
  Helix window, or (iPad) its own iPadOS window.
- **Controller and keyboard everywhere.** Not just the Library: Settings, every panel, game cards and sheets.
  D-pad, stick or arrow keys move; ✕ / A or Return presses, flips a switch or changes a choice; ○ / B or Escape goes
  back; **L1 / R1** or **[ ]** switch between Library and Settings. A hint bar shows your controller's real buttons.
- **Your controller, by name.** Next to the HELIX wordmark: the connected controller and keyboard with their logo
  (e.g. Sony DualSense, Backbone One PlayStation Edition, Magic Keyboard).
- **Controller test** (Settings → Controllers). A drawing of the controller you have (DualSense, Backbone, Xbox or
  generic) lights up as you press; it ticks off all 18 inputs, traces how far each stick reaches, and shows trigger
  pressure and whether it's analog.
- **Themes and motion.** Eight colour themes, a moving backdrop, light sweeps and floating cartridges, with a switch
  to turn motion off. Haptic clicks for playing, updating and removing games.
- **LocalDevVPN check.** Before a game with built-in JIT starts, Helix checks the VPN is on and says so if it isn't,
  with **Open LocalDevVPN** or **Play anyway**. Settings and the game's card show whether it's connected right now.
- **Widgets.** Small, medium and a new large size in your Helix theme: your last game with a Play button, the week as
  a chart, your streak and how long Helix stays signed. Lock Screen widgets for your last game and a signing countdown.
- **Storage that adds up.** Saved data left behind by games you removed is listed with its size and a delete button,
  instead of hiding in "Everything else".
- **iOS-style Settings.** Rebuilt in the style of iOS Settings, with Helix's colours.
- **The performance overlay works in Helix windows too.**

## Architecture

<p align="center">
  <img src="docs/architecture.jpg" width="60%" alt="Helix architecture: Helix screens, Helix Core, the LiveContainer engine, iOS and SideStore">
</p>

Helix's screens and its core (game runtime, JIT, multitasking, input and focus, services) live in Helix's own files.
LiveContainer's engine underneath is kept as close to upstream as possible, reached through a handful of one-line
hooks, so new LiveContainer releases merge cleanly.

## Features

- **Console-style Library.** A full-bleed hero that follows the app you select, shelves for Favourites, Running,
  Recent and All apps, and **Cover Flow** when you turn the phone sideways. Tap an app to select it, tap it again
  for its card. Search and sort from the top bar.
- **A card for every app.** Slides in from the right over the dimmed Library. Its size on disk, its data and its
  cache, how many times you have launched it, when you last played it, and when you installed it, with Play,
  Add to favourites, Clear cache, and Open data folder.
- **Launch profiles.** One named preset bundling JIT and its script, keep-screen-awake and orientation. Three come
  built in (**Standard**, **Game**, **Emulator (JIT)**); save your own from any app's settings and apply it to any
  other app in one tap.
- **Built-in JIT, no StikDebug needed.** Turn on **Launch with JIT** for an app and tap Play: the app launches
  full screen while Helix's helper attaches as the debugger in the background, then a small "JIT on" bubble
  confirms it. Pair once in **Settings → JIT**, on the device itself, no computer needed. Pick the script per app:
  **Universal** (the default), **Legacy**, **the app's own**, **your own imported `.js` file**, or none.
  [StikDebug](https://github.com/StikDebug/StikDebug) still works as a fallback, per app or for everything.
- **Get JIT back without relaunching.** If a game loses JIT (iOS pauses Helix's helper when you leave the game for a
  while), hold **L3 + R3** for 5 seconds or press **⌘J** (or **⌃J**) and it reconnects in place. Turn on **Reconnect
  automatically** in Settings → JIT to have Helix do it for you, or turn off **Keyboard shortcut (⌘J)** there if you
  don't want ⌘J.
- **Performance overlay.** FPS, GPU, CPU, memory and heat in a small glass bubble over any app. Pick the stats, the
  position (six spots) and clear or frosted glass from the app's card; tap the bubble to shrink it to one number.
- **Update alerts.** Helix checks the sources you've added for newer versions of your apps, badges them, and updates
  in one tap, keeping your data.
- **Widgets.** Home Screen (small, medium, large) and Lock Screen: your recent games, play time, streak and signing
  countdown. Tap a game to play.
- **Magic Keyboard.** Arrow keys move, Return plays or selects, Space opens the card, Escape goes back, **[ ]** switch
  tabs, everywhere in Helix.
- **Controller navigation.** D-pad or left stick moves through the Library and every screen; **A** plays or selects,
  **X** opens the card, **B** goes back, **L1 / R1** switch tabs. A **Nintendo layout** swaps the buttons to match, and
  it can be switched off. Set in Settings.
- **Add to Home Screen.** Put any app or game on your Home Screen as its own icon (Original, Light or Dark), which
  opens it straight in Helix.
- **Back up and restore.** Zip an app's data to Files or AirDrop, and restore it later. **Helix backs an app's data
  up automatically before you install an update over it** (the newest three are kept).
- **Install several apps at once.** Pick as many IPAs as you like and Helix installs them one after another, with a
  running count.
- **Storage at a glance.** The top of Settings shows what your apps use against your free space; tap it for a
  breakdown of every app.
- **Settings in the same style.** Storage, Data, the JIT-less check and Multitask open as cards over Settings, not
  as old-fashioned pages. Settings are pruned to what matters; the rarely used ones sit under **Advanced**.
- **Built for iOS and iPadOS 27.** The host is marked as a game and allowed to run at 120 Hz, so the apps inside get
  that too.
- **Setup and health.** Helix checks its own setup on launch and explains problems in plain English with a one-tap
  fix; per-app launch logs, a redacted **Copy diagnostics**, a Device and memory card, and a signing-expiry watcher.
- **Backups, save profiles and safe mode.** A backups browser (keeps the latest 2 per app by default), extra save
  profiles per app, adding files and ZIPs to an app, and a safe-mode launch that kicks in after two failed opens.
- **Library repair.** Finds damaged installs, data left behind by uninstalled apps and temporary files, shows how much
  space each uses, and cleans them up in one tap.
- **Checks IPAs before installing.** An encrypted App Store IPA, or one that can't run on this device, is stopped with a
  plain explanation instead of installing and failing.
- **To Install folder.** Put IPAs in Helix's **To Install** folder (Files app or AirDrop) and Helix installs them the next
  time you open it.
- **Battery and heat per app.** Helix notes how long each app runs, roughly how fast it drains the battery and how warm
  the phone gets, and compares them side by side in Settings → Usage. It samples once a minute, so it costs next to
  nothing, and you can turn it off.
- **Explains crashes and memory kills.** If an app crashes, or iOS closes it for using too much memory, Helix tells you
  next time you open it, in plain English, and notes it in the app's launch log.
- **Save history.** Before an app starts (at most every 30 minutes) and before an update, Helix copies its save files.
  Copies are instant and take almost no space until the game changes its files. Roll back from the app's card, or export
  and import saves there. It rolls back files; it isn't an emulator save state and doesn't resume mid-game.
- **Launch options.** Per-app language, launch arguments and environment variables, handy for ports built with SDL.
- **Update games in place.** Pick a newer IPA from a game's card and it replaces the old one in the same slot, keeping
  its saves, settings and look, with progress shown as it installs.
- **Re-signs in the background.** When SideStore gives you a new certificate, Helix re-signs your apps quietly instead of
  making you wait when you press Play.
- **A first-run guide.** Three steps from install to your first app.
- **Cover art and collections.** Your own picture for any app, and named shelves to group them.
- **Everything LiveContainer's runtime does.** Apps in their own data containers, JIT-less mode with a certificate
  from SideStore, multitasking windows, tweaks, locked and hidden apps.

## What you need

- An iPhone or iPad on **iOS or iPadOS 27 or later**.
- **[SideStore](https://github.com/SideStore/SideStore)** (or AltStore) to install Helix with your own Apple ID.
- **LocalDevVPN** (free on the App Store) connected, and Developer Mode on,
  if you run apps that need JIT (emulators, mostly).
- **Your own apps.** Helix runs `.ipa` files you provide.

## Install

1. Download `Helix.ipa` from [Releases](https://github.com/EhsanWaheed/helix/releases/latest) onto your device.
2. In SideStore, tap **+** in **My Apps** and choose `Helix.ipa`.
   When SideStore asks about extensions, choose **Keep App Extensions (Use Main Profile)**: Helix then costs just one
   of your free App IDs.
3. Open Helix, go to **Settings → JIT-Less → Import Certificate from SideStore**. This lets apps run without JIT.
4. Tap **+** to install your apps (an IPA, several IPAs, or a link), then tap **Play**.
5. For apps that need JIT: in **Settings → JIT**, tap **Pair this device**, then in iOS Settings go to
   **Privacy & Security → Developer Mode → Pair with Helix** and type the code Helix shows. Then open the app's
   card and switch on **Launch with JIT**.

Updating: install the new IPA over the old one. Your apps and their data stay.

## Controls

| | Controller | Keyboard |
|---|---|---|
| Move | **D-pad** or **left stick** | **Arrow keys** |
| Play / select / flip a switch | **A** (Cross) | **Return** |
| Open the card | **X** (Square) | **Space** |
| Back / close | **B** (Circle) | **Escape** (or ← at the left edge) |
| Library ⇄ Settings | **L1 / R1** | **[** / **]** |
| Change a choice | **←  →** on it | **←  →** on it |
| Leave the controller test | Hold **B** for a second | **Escape** |
| Re-enable JIT in a game | Hold **L3 + R3** for 5 s | **⌘J** / **⌃J** |

The Nintendo layout (Settings → **Controller layout**) swaps A/B and X/Y to match. App menu: **long-press** an app.

These controls move around Helix itself. Inside an app, the app handles the controller.

## Building from source

Xcode 27 or later, with the iOS 27 SDK.

```sh
git clone --recursive https://github.com/EhsanWaheed/helix.git
cd helix
xcodebuild archive -project LiveContainer.xcodeproj -scheme LiveContainer \
  -archivePath build/Helix -sdk iphoneos -arch arm64 -configuration Release
```

Leave signing as the project has it (ad-hoc): that is what embeds Helix's entitlements, the shared app group above
all, and without them JIT-less mode and multitasking can't work.

The `.app` ends up in `build/Helix.xcarchive/Products/Applications/`; zip it inside a `Payload` folder to make an
IPA. SideStore re-signs the IPA with your Apple ID when you install it. GitHub Actions builds the
release IPA the same way (`.github/workflows/build-ipa.yml`; see `docs/RELEASING.md`).

## Licence and credits

Helix is free software under the **GNU Affero General Public License v3.0** (see `LICENSE`), with no warranty.

It is a fork of [LiveContainer](https://github.com/LiveContainer/LiveContainer) by khanhduytran0 and contributors,
also AGPL-3.0, and keeps its history. Built-in JIT uses StikDebug's
[idevice](https://github.com/jkcoxson/idevice) library and JIT scripts
([StikDebug](https://github.com/StikDebug/StikDebug), AGPL-3.0). The Library design follows the console look of my
IPTV player, Prism.
