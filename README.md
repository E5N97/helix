<div align="center">

<img src="docs/assets/hero.svg" width="900" alt="Helix: a console-style home for your iOS games. iOS and iPadOS 27, built-in JIT, Play Together, open source.">

# Helix

**A console-style home for the iOS games and apps you run on your iPhone and iPad.**

Games as cartridges · Play Together with friends · floating game windows · built-in JIT · a controller that works everywhere

[![Version 3.0](https://img.shields.io/badge/version-3.0-ff7a8a)](https://github.com/E5N97/helix/releases/latest)
[![iOS 27+](https://img.shields.io/badge/iOS%20%26%20iPadOS-27%2B-8a7cff)](#what-you-need)
[![Licence: AGPL-3.0](https://img.shields.io/badge/licence-AGPL--3.0-6b6b6b)](LICENSE)
[![Built on LiveContainer](https://img.shields.io/badge/built%20on-LiveContainer-3a8f5c)](https://github.com/LiveContainer/LiveContainer)
[![Discord](https://img.shields.io/badge/Discord-join%20the%20server-5865F2?logo=discord&logoColor=white)](https://discord.gg/vtvraWMEdE)

**[⬇︎ Download Helix.ipa](https://github.com/E5N97/helix/releases/latest)** ·
**[First time? Start here](docs/GETTING_STARTED.md)** · **[Join the Discord](https://discord.gg/vtvraWMEdE)** · [What it does](#what-it-does) · [What's new](#new-in-30) · [HelixHub beta](#helixhub-beta) · [Install](#install) · [Controls](#controls) · [Architecture](#architecture)

<br>

<img src="docs/screenshots/ipad-console.jpg" width="92%" alt="The Console Library on iPad: a row of games along the top and a big cartridge for the selected game">

</div>

<br>

Helix is an alternative, console-inspired experience built on the LiveContainer foundation. It brings app and game management, installation, JIT, backups and library organisation together in one integrated interface.

Helix is designed to make the existing sideloading ecosystem more approachable and seamless, while continuing to acknowledge and build upon the projects that make it possible.

> [!NOTE]
> **Helix is still in development.** It's made by one developer, with updates roughly every two weeks.
> This is a beta, so expect some bugs, and please [report anything that goes wrong](https://github.com/E5N97/helix/issues).
> For help, update news and requests, [join the Helix Discord](https://discord.gg/vtvraWMEdE).
>
> **New: [HelixHub beta](#helixhub-beta).** SideStore, built into Helix and restyled to match it. Try it from the
> [HelixHub beta pre-release](https://github.com/E5N97/helix/releases/tag/helixhub-beta); setup, pairing file steps and
> common errors are in the [HelixHub guide](docs/HelixHub.md).
>
> **On iOS 26?** Try the [experimental iOS 26 build](https://github.com/E5N97/helix/releases/tag/ios26-experimental) and tell us how it goes ([testers wanted](https://github.com/E5N97/helix/discussions/17)).

### Add Helix to SideStore

1. Copy the Helix source address:

   ```
   https://raw.githubusercontent.com/E5N97/helix/main/source.json
   ```

2. In **SideStore**, go to **Sources** → **+**, paste the address and add it.
3. Install **Helix** from the source. When asked about app extensions, choose **Keep App Extensions (Use Main Profile)**.
4. Open Helix: the **Get started** guide walks you through the rest.

New updates then appear in SideStore like any other app. Works in AltStore too. Rather install the IPA yourself, or
need more detail? See [Install](#install) and the [Getting started guide](docs/GETTING_STARTED.md).

Helix runs other iOS apps inside itself and gives them a library that feels like a games console: big art,
cartridges, Cover Flow, a controller that reaches every screen, and a card for every game with its storage, play
history, launch options and backups.

It is built on [**LiveContainer**](https://github.com/LiveContainer/LiveContainer), whose runtime does the hard part:
running an app inside another app, with its own data. Helix keeps that runtime and replaces everything around it,
for iOS and iPadOS 27 and later.

> [!NOTE]
> **🔒 Your data stays on your device.** Helix has no accounts, analytics, tracking, ads or server of its own. Your
> apps, their data, keychain items and logins stay inside Helix's storage on your device. It only goes online to
> download what you ask for (an IPA, an app source) and, for built-in JIT, Apple's Developer Disk Image. JIT talks
> only to your own device over WireGuard or LocalDevVPN, and your pairing file never leaves it. **Play Together**
> (off until you turn it on) connects straight to the other players' devices, on your Wi-Fi or over your own
> Tailscale network: there's no Helix server in between.
>
> The IPA contains **no apps and no games**: you install your own. Every release is built from this repository by
> GitHub Actions, with a check that nothing personal is inside. Only install Helix from this page's
> [Releases](https://github.com/E5N97/helix/releases/latest).

## What it does

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/cards-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/cards-light.svg">
  <img src="docs/assets/cards-dark.svg" width="900" alt="What Helix does: games as cartridges that drop into a slot, Play Together streaming the host's game to friends, built-in JIT with a JIT on bubble, a controller or keyboard that moves focus everywhere, Helix windows that shrink to a dock, and save copies you can roll back to">
</picture>

More in [Everything Helix does](#everything-helix-does).

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/ipad-cartridges.jpg" alt="The Cartridges Library on iPad: details beside Cover Flow, with a cartridge shelf along the bottom"></td>
    <td width="50%"><img src="docs/screenshots/play-together.jpg" alt="Play Together opened from the Helix bar in Rayman Legends: host, nearby players, or join over Tailscale"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Cartridges on iPad</b> · details beside Cover Flow, every game on the shelf</sub></td>
    <td align="center"><sub><b>Play Together</b> · host from the Helix bar, or join nearby and over Tailscale</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/ipad-card.jpg" alt="A game's card on iPad: storage, play time, launch options including compatibility mode and safe mode, and JIT"></td>
    <td><img src="docs/screenshots/multitasking.jpg" alt="Two games in Helix windows, with the dock"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>The game card</b> · storage, play time, launch options and JIT</sub></td>
    <td align="center"><sub><b>Helix windows</b> · several games at once, minimised to the dock</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/iphone-cartridges.jpg" alt="The Cartridges Library on iPhone, with the connected Backbone shown next to HELIX"></td>
    <td><img src="docs/screenshots/iphone-play-together.jpg" alt="Cover Flow on iPhone, with a nearby iPad hosting Rayman Legends and a Join button"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Cartridges on iPhone</b> · your controller shown by name</sub></td>
    <td align="center"><sub><b>Join from the Library</b> · nearby hosts show up with a Join button</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/coverflow.jpg" alt="Cover Flow on iPhone: games as cartridges, with the connected Backbone shown next to HELIX"></td>
    <td><img src="docs/screenshots/controller-test.jpg" alt="The controller test, drawing the connected Backbone"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Cover Flow on iPhone</b> · the Classic landscape style</sub></td>
    <td align="center"><sub><b>Controller test</b> · draws the pad you have and ticks off every input</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-controller.jpg" alt="Settings driven with a controller, with button hints"></td>
    <td></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Settings with a controller</b> · hints use your pad's own buttons</sub></td>
    <td></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/library.png" width="30%" alt="The Library in portrait: hero, shelves and favourites">
  <img src="docs/screenshots/card.png" width="30%" alt="A game's card: storage, launch profile, options">
  <img src="docs/screenshots/settings.png" width="30%" alt="Settings, in iOS style">
</p>

## HelixHub beta

> [!NOTE]
> **HelixHub is in beta.** Get it from the [HelixHub beta pre-release](https://github.com/E5N97/helix/releases/tag/helixhub-beta)
> (install it with [iloader](https://github.com/nab138/iloader)) and read the [HelixHub guide](docs/HelixHub.md) for
> the first sign-in, the [pairing file steps](docs/HelixHub.md#pairing-file) and
> [errors you may see](docs/HelixHub.md#errors-you-may-see). The normal Helix release still uses SideStore, as
> described in [Install](#install).

HelixHub is SideStore, stripped down to what Helix players need, restyled to look like Helix and **built into Helix**.
Tap the HelixHub bubble in Helix's top bar to open it; tap back to return to your games. It replaces the separate
SideStore app, and Helix reopens on HelixHub if that's where you left it.

<table>
  <tr>
    <td width="33%" valign="top">
      <h4>🔑 Sign-in that fixes itself</h4>
      Apple's 503 errors, the anisette server choice and sync, and -20970 and -29004 errors are sorted out for you.
      Once Apple accepts a sign-in, HelixHub keeps it, so it only takes a moment's patience the first time.
    </td>
    <td width="33%" valign="top">
      <h4>🩺 Check everything</h4>
      One button checks the internet, Apple's sign-in, the sign-in server, the pairing file, the VPN and the iPhone
      connection, and fixes what it can.
    </td>
    <td width="33%" valign="top">
      <h4>🔐 VPN without the faff</h4>
      WireGuard's Helix tunnel with em_proxy started automatically, or LocalDevVPN. HelixHub picks up the pairing
      file and certificate Helix's built-in JIT already has.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h4>📦 Every install asks</h4>
      <b>Play inside Helix</b> (no app slot used) or <b>install as its own app</b> (uses one of a free account's 3
      app slots; Helix always holds one).
    </td>
    <td valign="top">
      <h4>💤 Offload and App IDs</h4>
      Offload an app to free its slot, with its data backed up, and turn it back on later. The App ID list shows which
      app or extension uses each ID and when it frees up.
    </td>
    <td valign="top">
      <h4>🎨 Settings and Appearance</h4>
      Refresh when HelixHub opens, expiry reminders, recommended sources, and Appearance: theme, accent colour, moving
      light, and a Liquid Glass switch shared with Helix.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h4>🎮 Controller and keyboard</h4>
      Every screen works with a controller or keyboard on iPhone and iPad, with on-screen hints in your controller's
      own button symbols.
    </td>
    <td valign="top">
      <h4>⚡ Shortcuts</h4>
      <b>Refresh HelixHub Apps</b> in the Shortcuts app, ready for automations: refresh everything on a schedule or
      when you plug in.
    </td>
    <td valign="top">
      <h4>⏳ Widget and Control</h4>
      A Lock Screen and Home Screen widget counting down each app's days, with a refresh button, plus a refresh
      control for Control Center and the Lock Screen.
    </td>
  </tr>
</table>

How it fits into Helix is in [Architecture](#helixhub-inside-helix).

## New in 3.0

<table>
  <tr>
    <td width="33%" valign="top">
      <h4>👥 Play Together (Beta)</h4>
      Play with friends nearby or over Tailscale. In stream mode the host's game streams to everyone else, who
      <b>don't need the game</b>: their controllers come back as players 2, 3 and 4.
    </td>
    <td width="33%" valign="top">
      <h4>🕹️ Console and Cartridges</h4>
      Two new landscape Library styles: a console home screen with a row of games and a big hero card, or details
      beside Cover Flow with a cartridge shelf. On iPad, swipe with two fingers to move between games.
    </td>
    <td width="33%" valign="top">
      <h4>🔐 JIT over WireGuard</h4>
      LocalDevVPN is off the App Store, so built-in JIT can now use WireGuard (free). Helix adds the tunnel for
      you, and it carries only Helix's JIT connection.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h4>🛟 Launch options per game</h4>
      <b>Run in compatibility mode</b> for games that need it, and <b>Always launch in safe mode</b>, with JIT kept
      on for emulators.
    </td>
    <td valign="top">
      <h4>🧭 Helix bar auto-hide</h4>
      The in-game bar tucks away to a sliver at the edge of the screen after 3 seconds. Tap it to bring it back.
    </td>
    <td valign="top">
      <h4>🧩 For game makers</h4>
      A Play Together SDK: one Info.plist key gives a game online co-op through stream mode. See the
      <a href="docs/PlayTogether.md">developer guide</a> and the <a href="samples/PlayTogetherStream">sample</a>.
    </td>
  </tr>
</table>

Also: a game whose JIT can't run on iOS 26 and later is stopped with an explanation instead of freezing, and the new
settings are translated into all 10 languages. Full notes in [RELEASE_NOTES.md](RELEASE_NOTES.md).

<details>
<summary><b>New in 2.0</b></summary>

<table>
  <tr>
    <td width="33%" valign="top">
      <h4>🎮 Games as cartridges</h4>
      Cover Flow and the shelves show every game as a cartridge tinted from its art. Play drops it into the slot
      with a haptic click.
    </td>
    <td width="33%" valign="top">
      <h4>🪟 Helix windows</h4>
      Run games in floating windows over Helix, several at once: full screen, minimise, and a dock you can drag,
      shrink or stand up on either edge.
    </td>
    <td width="33%" valign="top">
      <h4>🕹️ Controller everywhere</h4>
      Settings, panels, cards and sheets all work with a controller or Magic Keyboard. L1 / R1 switch tabs.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h4>🏷️ Your controller, by name</h4>
      DualSense, Backbone One, Xbox, Magic Keyboard: shown next to HELIX with its logo.
    </td>
    <td valign="top">
      <h4>✅ Controller test</h4>
      A drawing of your pad lights up as you press: 18 inputs ticked off, stick reach traced, trigger pressure shown.
    </td>
    <td valign="top">
      <h4>🎨 Themes and motion</h4>
      Eight colour themes, a moving backdrop, light sweeps and floating cartridges, with a switch to turn motion off.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h4>🔌 LocalDevVPN check</h4>
      Before a JIT game starts, Helix makes sure the VPN is on, and shows its state in Settings and on the card.
    </td>
    <td valign="top">
      <h4>📊 Widgets</h4>
      Small, medium and large in your theme: last game, the week as a chart, your streak, signing countdown. Plus
      Lock Screen widgets.
    </td>
    <td valign="top">
      <h4>🗂️ Storage that adds up</h4>
      Saved data from games you removed is listed with its size and a delete button, not hidden in "Everything else".
    </td>
  </tr>
</table>

Also: iOS-style Settings and App settings in Helix's colours, full Magic Keyboard support (Tab switches tabs, keycap
hints), and the performance overlay now works in Helix windows.

</details>

## Everything Helix does

<details>
<summary><b>Library and cards</b></summary>

- **Console-style Library.** A full-bleed hero that follows the game you select, shelves for Favourites, Running,
  Recent and All, and a landscape Library when you turn the device sideways: **Console**, **Cartridges** or (iPhone)
  the original **Cover Flow**, set in Settings → Theme. Search and sort from the top bar.
- **A card for every game.** Slides in over the dimmed Library: size on disk, data and cache, launches, when you last
  played and when you installed it, with Play, Open in, launch options, saves and backups. ← → step between games.
- **Launch profiles.** Presets bundling JIT and its script, keep-screen-awake and orientation: **Standard**, **Game**,
  **Emulator (JIT)**, or your own.
- **Cover art and collections.** Your own picture for any game, and named shelves to group them.
- **Add to Home Screen.** Any game as its own Home Screen icon that opens straight in Helix.

</details>

<details>
<summary><b>JIT</b></summary>

- **Built-in JIT, no StikDebug needed.** Turn on **Launch with JIT** and tap Play: the game launches full screen
  while Helix's helper attaches as the debugger, and a small "JIT on" bubble confirms it. Pair once in
  **Settings → JIT**, on the device itself. Scripts per game: **Universal**, **Legacy**, **the app's own**, **your own
  `.js`**, or none. [StikDebug](https://github.com/StikDebug/StikDebug) still works as a fallback.
- **Get JIT back without relaunching.** Hold **L3 + R3** for 5 seconds or press **⌘J** and it reconnects in place, or
  turn on **Reconnect automatically**.
- **JIT over WireGuard** (free on the App Store): **Settings → JIT → Use WireGuard** adds the Helix tunnel and checks
  the connection. **LocalDevVPN** still works, and Helix checks whichever you use before every built-in JIT launch.
- **Stuck JIT games stop with an explanation.** A game whose JIT doesn't support iOS 26 and later (PPSSPP's Dynarec,
  for example) is stopped instead of freezing, with what to do next.

</details>

<details>
<summary><b>Playing</b></summary>

- **Open in** per game: Full screen, Helix window, or (iPad) its own iPadOS window.
- **Performance overlay.** FPS, GPU, CPU, memory and heat in a small glass bubble; pick the stats, position and glass
  style; tap to shrink it.
- **Launch options.** Per-game language, launch arguments and environment variables, handy for SDL ports.
- **Safe mode** after two failed opens, **Always launch in safe mode** per game (with JIT kept on if you want), **Run
  in compatibility mode**, and plain-English explanations of crashes and memory kills.
- **The Helix bar** in every game: screenshot, keep awake, sound, Play Together, JIT and more, auto-hiding to a sliver
  at the edge of the screen.
- **Built for iOS and iPadOS 27**, allowed to run at 120 Hz.

</details>

<details>
<summary><b>Play Together (Beta)</b></summary>

- **Nearby and Tailscale.** Turn on **Settings → Play Together**: other players on your Wi-Fi show on the Library with
  what they're playing, and friends on other networks can join over [Tailscale](https://tailscale.com) by name or
  100.x address.
- **Host and join.** Hold a game and choose **Host Play Together**, or host from the Helix bar. The host accepts each
  player.
- **Stream mode.** In games that support it, the host's picture and sound stream to the others, who don't need the
  game. Their controllers come back to the host's game as extra players. Try it with any local co-op game: its
  settings → **Play Together (Beta)** → **Stream to guests (test)**.
- **For game makers:** the [Play Together guide](docs/PlayTogether.md) covers stream mode (one Info.plist key), optional
  calls, and channels for your own netcode. A [sample game](samples/PlayTogetherStream) shows it all.

</details>

<details>
<summary><b>Saves, updates and storage</b></summary>

- **Save history.** Instant copies of a game's saves before it starts (at most every 30 minutes) and before an
  update; roll back, export or import from the card.
- **Back up and restore** a game's data to Files or AirDrop; Helix backs up automatically before installing an update.
- **Update alerts** from the sources you add, and **update in place** from a newer IPA, keeping saves and settings.
- **Storage** at a glance, per game, with leftovers from removed games and one-tap uninstall (keep or delete data).
- **Library repair** for damaged installs and temporary files.
- **Install several IPAs at once**, a **To Install** folder, checks that stop encrypted or incompatible IPAs, and
  background re-signing when SideStore gives you a new certificate.

</details>

<details>
<summary><b>Setup and health</b></summary>

- **Setup and health** checks Helix's own setup on launch and explains problems with a one-tap fix; launch logs, a
  redacted **Copy diagnostics**, Device and memory, and a signing-expiry watcher with reminders.
- **Battery and heat per game**, sampled once a minute (you can turn it off).
- **A first-run guide**, three steps from install to your first game.
- **Everything LiveContainer's runtime does**: separate data containers, JIT-less mode with a SideStore certificate,
  tweaks, locked and hidden apps.

</details>

## What you need

- An iPhone or iPad on **iOS or iPadOS 27 or later**. On iOS 26, there's an [experimental build](https://github.com/E5N97/helix/releases/tag/ios26-experimental) to test.
- **[SideStore](https://github.com/SideStore/SideStore)** (or AltStore) to install Helix with your own Apple ID. Or try
  the [HelixHub beta](#helixhub-beta), which builds it into Helix and is installed with iloader instead.
- For games that need JIT (emulators, mostly): **WireGuard** (free on the App Store) or **LocalDevVPN**, and Developer
  Mode on.
- For Play Together over the internet: the free **Tailscale** app on both devices. On the same Wi-Fi you need nothing
  extra.
- **Your own games and apps** as `.ipa` files.

## Install

> [!TIP]
> **New to Helix or SideStore?** Follow the [step-by-step Getting started guide](docs/GETTING_STARTED.md): five
> steps, each with what you should see before moving on.

**Easiest: add the Helix source** to SideStore (or AltStore), and Helix updates appear there like any other app:

```
https://raw.githubusercontent.com/E5N97/helix/main/source.json
```

In SideStore go to **Sources → +**, paste the address above, then install **Helix** from the source. Choose **Keep App
Extensions (Use Main Profile)** when asked, and carry on from step 3 below.

**Or install the IPA yourself:**

1. Download `Helix.ipa` from [Releases](https://github.com/E5N97/helix/releases/latest) onto your device.
2. In SideStore, tap **+** in **My Apps** and choose `Helix.ipa`. When asked about extensions, choose **Keep App
   Extensions (Use Main Profile)**: Helix then uses just one of your free App IDs, and Helix windows work.
3. Open Helix. In the **Get started** guide, tap **Import from SideStore** (or later: **Settings → SideStore
   certificate → Import Certificate From SideStore**), so games run without JIT. **Settings → Setup and health**
   should then show a green tick for the certificate.
4. Tap **+** to install your games (one IPA, several, or a link), then **Play**.
5. For games that need JIT: install **WireGuard** and add the Helix tunnel in **Settings → JIT → Use WireGuard**. Then
   **Settings → JIT → Pair this device**, and in iOS Settings go to **Privacy & Security →
   Developer Mode → Pair with Helix** and type the code. Switch on **Launch with JIT** on the game's card.

**Updating:** with the source added, update Helix from SideStore. Otherwise install the new IPA over the old one, keeping
extensions. Either way your games and their data stay.

## Controls

| | Controller | Keyboard |
|---|---|---|
| Move | **D-pad** or **left stick** | **Arrow keys** |
| Play / select / flip a switch | **A** (✕) | **Return** |
| Open the card | **X** (□) | **Space** |
| Back / close | **B** (○) | **Escape** (or ← at the left edge) |
| Library ⇄ Settings | **L1 / R1** | **Tab** / **⇧ Tab** (or **[** / **]**) |
| Change a choice | **← →** on it | **← →** on it |
| Leave the controller test | Hold **B** (○) for a second | **Escape** |
| Re-enable JIT in a game | Hold **L3 + R3** for 5 s | **⌘J** / **⌃J** |

The Nintendo layout (Settings → **Controller layout**) swaps A/B and X/Y. Long-press a game for its menu.
These controls move around Helix; inside a game, the game handles the controller. Hints on screen show your own
controller's buttons, or keycaps when a keyboard is connected; a Magic Keyboard shows by name with an Apple logo.

## Architecture

<p align="center">
  <img src="docs/architecture-3.0.jpg" width="62%" alt="Helix 3.0 architecture: Helix screens, Helix Core with Play Together and JIT over WireGuard, the LiveContainer engine, iOS and SideStore">
</p>

Helix's screens and its core (game runtime, JIT, multitasking, input and focus, services) live in Helix's own files.
Screens and services work with Helix's own game type, `HelixGame`; LiveContainer's app record sits underneath it as
the engine's handle. LiveContainer's engine stays as close to upstream as possible, reached through a handful of
small hooks, so new LiveContainer releases merge cleanly.

**Play Together** runs inside the game's own process (`Helix/Runtime/`), next to the game runtime and the Helix bar.
Players find each other on the local network (Bonjour) or over Tailscale and connect directly: there's no Helix
server. In stream mode the host captures the game's picture and sound and sends them to the guests, and each guest's
controller comes back as a virtual controller (player 2, 3 or 4). Games can opt in with one Info.plist key, or use
the public `HelixPlayTogether.h` for more control: see the [Play Together guide](docs/PlayTogether.md).

**Built-in JIT** pairs once with the device, then attaches an invisible helper debugger when a game launches. It
reaches the device's own debug services through a loopback tunnel: **WireGuard** (new in 3.0, set up from Helix) or
LocalDevVPN. Nothing leaves the device.

### HelixHub inside Helix

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/helixhub-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/helixhub-light.svg">
  <img src="docs/assets/helixhub-dark.svg" width="900" alt="HelixHub inside Helix: a bubble in Helix's top bar opens HelixHub, a stripped-down SideStore bundled as a framework. They share an app group and keychain. A LiveProcess runs HelixHub for the Shortcuts refresh, the widget reads Helix/Widget/hub.json, and pairing goes over WireGuard with built-in em_proxy, or LocalDevVPN">
</picture>

**HelixHub** (in beta, see the [HelixHub guide](docs/HelixHub.md)) is a stripped-down fork of SideStore, bundled inside Helix as
`Frameworks/SideStoreApp.framework` and run as a guest, the way Helix runs games. Helix opens it from a bubble in its
top bar, and HelixHub hands back to Helix the same way. SideStore's own code stays as close to upstream as possible,
so new SideStore releases merge cleanly; the Helix look, the fixes and the extras sit on top.

- **Shared app group and keychain.** Helix and HelixHub share the pairing file, the certificate and the Liquid Glass
  setting, so built-in JIT and HelixHub never need setting up twice.
- **Built-in em_proxy.** With WireGuard, HelixHub starts em_proxy itself behind Helix's tunnel; LocalDevVPN works
  too. Like JIT, the connection only ever goes to your own device.
- **Shortcuts.** Helix's App Intents extension adds **Refresh HelixHub Apps**, which opens HelixHub and refreshes
  Helix and every app it installed, so automations can keep everything signed.
- **Sign-in.** HelixHub presents a current Mac to Apple, paces new sign-in identities after a -29004 refusal (up to 4,
  a few seconds apart) and keeps the one Apple accepts.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/helixhub-signin-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/helixhub-signin-light.svg">
  <img src="docs/assets/helixhub-signin-dark.svg" width="900" alt="How HelixHub signs in: one tap; the sign-in helper gets an identity ready; Apple checks it. Accepted identities are kept for good; after a -29004 refusal HelixHub makes a new one 8 seconds later, up to 4, then pauses for about an hour.">
</picture>

- **Source.** HelixHub is AGPL v3, like SideStore. Its full source is on the
  [`helixhub-source`](https://github.com/E5N97/helix/tree/helixhub-source) branch; the Helix side is on
  [`helixhub`](https://github.com/E5N97/helix/tree/helixhub).
- **The widget** reads `Helix/Widget/hub.json` in the shared app group, which HelixHub keeps up to date, for its
  countdowns. Its refresh button and the Control Center control start the same refresh.

The logic that doesn't need a device (version comparison, source updates, storage sums, focus movement, play history)
lives in the **Helix Core** Swift package (`Helix/Core/`), with tests that run on every release build.

### Where the code is

Everything Helix adds is in the `Helix/` folder. Everything outside it is LiveContainer, kept as close to upstream as
possible.

| Folder | What's in it |
|---|---|
| `Helix/App/` | Helix's screens and services: Library, game card, Settings, controller and keyboard focus, Helix windows, save history, updates, health checks |
| `Helix/App/JIT/` | Built-in JIT: pairing, the invisible helper debugger, JIT scripts, WireGuard |
| `Helix/Runtime/` | Code that runs inside the game's process: the game runtime, the Helix bar, JIT re-enable, and Play Together (sessions, stream mode, the public `HelixPlayTogether.h`) |
| `docs/PlayTogether.md`, `samples/` | The Play Together guide for game makers, and a sample game |
| `Helix/Core/` | The Helix Core Swift package and its tests |
| `Helix/Widget/` | Home Screen and Lock Screen widgets |

LiveContainer's own files carry only small changes: hooks into these folders (usually one `#import` and one call), Helix's name and app IDs, and a few fixes.

## Building from source

Xcode 27 or later, with the iOS 27 SDK.

```sh
git clone --recursive https://github.com/E5N97/helix.git
cd helix
xcodebuild archive -project LiveContainer.xcodeproj -scheme LiveContainer \
  -archivePath build/Helix -sdk iphoneos -arch arm64 -configuration Release
```

Run the tests with `swift test --package-path Helix/Core`.

Leave signing as the project has it (ad-hoc): that embeds Helix's entitlements, the shared app group above all,
without which JIT-less mode and multitasking can't work. The `.app` ends up in
`build/Helix.xcarchive/Products/Applications/`; zip it inside a `Payload` folder to make an IPA, and SideStore
re-signs it with your Apple ID. Releases are built the same way by GitHub Actions
(`.github/workflows/build-ipa.yml`; see `docs/RELEASING.md`).

## Licence and credits

Helix is free software under the **GNU Affero General Public License v3.0** (see `LICENSE`), with no warranty.

It is a fork of [LiveContainer](https://github.com/LiveContainer/LiveContainer) by khanhduytran0 and contributors,
also AGPL-3.0, and keeps its history. Built-in JIT uses StikDebug's [idevice](https://github.com/jkcoxson/idevice)
library and JIT scripts ([StikDebug](https://github.com/StikDebug/StikDebug), AGPL-3.0). The Library design follows
the console look of my IPTV player, Prism.

An independent project, not affiliated with or endorsed by the LiveContainer team, Apple, Sony, Backbone, or anyone
whose apps you run in it.
