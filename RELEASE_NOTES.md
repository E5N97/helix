## Helix 3.0.3

The file picker's Recents and Shared tabs work.

### Fixed

- **Recents and Shared load in the file picker.** They used to spin forever, both in Helix (installing or updating
  an IPA, imports) and in games. They take a few seconds to fill in, as they do in the Files app. There's nothing to
  set up, and **Fix file picker** is no longer needed for this.

### Updating

With the Helix source added, update in SideStore. Otherwise install the new IPA over the old one and choose **Keep App
Extensions (Use Main Profile)**. Your games, saves and settings stay.

---

## Helix 3.0.2

External drives for games.

### Added

- **Folders on an external SSD or USB drive.** Games that let you choose a folder, like BCD's External SSD option,
  can now use one on a drive plugged into your iPhone or iPad. The folder is used where it is, not copied, and the
  game remembers it after you close Helix. There's nothing to set up. Tested with BCD: adding the drive, installing
  a game to it and playing from it. Thanks to the BCD developer for tracking down the cause.

### Fixed

- **Choosing a folder in a game opens the proper folder picker again**, and the folder is no longer copied to a
  temporary place iOS empties.

### Good to know

- If a game loses a drive after you unplug it or restart your device, choose the folder again. That's an iOS
  limit.

### Updating

With the Helix source added, update in SideStore. Otherwise install the new IPA over the old one and choose **Keep App
Extensions (Use Main Profile)**. Your games, saves and settings stay.

---

## Helix 3.0.1

A quick fix for Helix 3.0.

### Fixed

- **Screenshots from the Helix bar are no longer black in Photos.** Helix now saves an ordinary copy of the
  picture, and if iOS hands it a blank screen it captures the game another way.

### Updating

With the Helix source added, update in SideStore. Otherwise install the new IPA over the old one and choose **Keep App
Extensions (Use Main Profile)**. Your games, saves and settings stay.

---

## Helix 3.0

Play Together: play games with friends, nearby or over the internet. Plus a new landscape Library, JIT over
WireGuard, and more control over how each game launches.

> [!IMPORTANT]
> **PPSSPP: JIT isn't supported.** PPSSPP's JIT (Dynarec) doesn't work on iOS 26 and later, and the PPSSPP
> developer has confirmed they don't support it. It isn't something Helix can fix. Turn **Launch with JIT** off for
> PPSSPP and use **Settings → System → CPU core → IR Interpreter** in PPSSPP, which runs well on recent iPhones
> and iPads.

### Added

- **Play Together (Beta).** Off until you turn it on in **Settings → Play Together**. iOS then asks once to let
  Helix use your local network.
  - **Stream mode:** in games that support it, the host's game streams to the other players, who **don't need the
    game**. Their controllers come back to the host's game as players 2, 3 and 4, so local co-op becomes online
    co-op. The guest's screen has its own Helix bar (picture size, sound, leave).
  - **Nearby:** other players with Play Together on show on the Library with what they're playing, and a Join button.
  - **Tailscale:** with the Tailscale app on, join a friend on another network by their Tailscale name or 100.x
    address. Helix remembers who you've joined and lists them when they're online.
  - **Hosting:** hold a game in the Library and choose **Host Play Together**, or host from the Helix bar in a game.
    The host gets an **Accept / Decline** prompt for each player.
  - **Try any game:** a game's settings → **Play Together (Beta)** → **Stream to guests (test)** streams games that
    don't declare support yet. Best for games with local co-op.
  - **Log:** Settings → Play Together → **Share log**, to help find problems.
- **Landscape Library styles** (Settings → Theme → **Landscape Library**):
  - **Console:** a row of games along the top and a big hero card, like a games console home screen. On iPad,
    swipe with two fingers over the games to move between them.
  - **Cartridges:** details beside Cover Flow, with a cartridge shelf along the bottom.
  - **Classic** (iPhone): the original Cover Flow.
- **JIT over WireGuard:** LocalDevVPN is off the App Store, so built-in JIT can now use WireGuard instead
  (Settings → JIT → **Use WireGuard**). It's free and carries only Helix's JIT connection. LocalDevVPN still works.
- **Per-game launch options** (a game's card → Launch):
  - **Run in compatibility mode:** for games that only work the way iOS runs older apps.
  - **Always launch in safe mode:** every launch starts without the game's own tweaks. **Keep JIT in safe mode**
    (on by default) keeps JIT working, for emulators like PPSSPP.
- **Helix bar auto-hide:** the bar can tuck away to a sliver at the edge of the screen after 3 seconds. Tap the
  sliver to bring it back.
- **For game makers:** Play Together has an SDK. One Info.plist key turns on stream mode, with optional calls
  for more control. Read the guide in `docs/PlayTogether.md` and the sample in `samples/PlayTogetherStream`.

### Changed

- A game whose JIT can't run on iOS 26 and later (it runs code without asking Helix to prepare memory) no longer
  freezes forever: Helix stops it and explains what to do. For **PPSSPP**, set **Settings → System → CPU core →
  IR Interpreter**: PPSSPP's own JIT isn't supported on iOS 26 and later.
- The new settings and Play Together are translated into all 10 languages.
- The Helix bar's sheets have a darker glass so they stay readable over bright scenes.

### Fixed

- Nearby devices no longer go missing until you switch hosting off and on or change your name: Helix looks again when
  you come back to it, when the network changes, when you open Play Together, and every 30 seconds.
- With a game open in a Helix window, the keyboard and controller now belong to the game only. Before, Escape,
  arrows and Return (or A and B) also moved or closed things in Helix behind it.
- A game in its own iPad window (not a Helix window): **Close** on the Helix bar now quits it, closes its window and
  returns to Helix, and **Minimise** brings Helix forward. Before, neither did anything.
- Screenshots from the Helix bar no longer squash some games (Rayman Legends) into a corner.
- Inside a game, other players' Helix version showed as 1.0. It shows the real version now.
- Coming back to Helix sometimes said to check Local Network when the system's network discovery had just restarted.
  Helix now starts listening again on its own.
- Importing a JIT script for a game no longer asks to replace the game's data.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.20

Helix in your language.

### Added

- **Helix speaks 10 more languages:** Simplified Chinese, Traditional Chinese, Japanese, Korean, Spanish, French,
  German, Italian, Portuguese (Brazil) and Russian. Helix follows your iPhone or iPad's language: change it in iOS **Settings → General → Language & Region**.
- Helix is designed in English first, so some translations may be slightly off. A note at the bottom of Helix's
  Settings says so. Tell us on Discord if something reads wrong.

### Not translated yet

- The Home Screen widget and the in-game Helix bar are still in English.
- Diagnostic reports stay in English, so they can be read when you share them for help.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.19

The Helix bar: quick controls inside every game.

### Added

- **The Helix bar.** A glass bar on the right edge of the screen in every game you open from Helix. It starts folded
  as a small Helix tab; tap it to open the bar:
  - **Frame rate overlay:** tap to turn it on or off. Hold it to choose which corner the overlay sits in.
  - **Re-enable JIT:** for games opened with built-in JIT, the same as holding L3 + R3 or pressing Cmd+J.
  - **Keep screen awake**, **Sound** (mute and unmute) and **Screenshot** (saved to Photos).
  - **Home:** returns to Helix. In a Helix window, choose **Minimise** to keep the game running in the dock, or
    **Close**.
  - The **up/down button** stacks the buttons into two rows.
  - **Hold the Helix logo** and drag to move the bar up or down the edge.

  Switch it off for a game on its card, under **While playing → Helix bar**. Choose its buttons and how it behaves in
  **Settings → In game → Customise Helix bar**.

### Changed

- **The performance overlay is one setting for every game**, in **Settings → In game**, with its customise menu. It
  was on each game's card before. If you'd switched it on for any game, it starts on.

### Fixed

- **JIT Test connection** no longer asks for a "Lockdown" pairing file: idevice_pair's normal pairing file works.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.18

The right certificate, every time, and clearer JIT errors.

### Fixed

- **Helix keeps the certificate from the SideStore that installed it.** If you have both SideStore and
  LiveContainer+SideStore, or SideStore has made a new certificate since you imported yours, Helix now notices,
  fetches the right one, and won't swap a working certificate for a wrong one. If it can't, **Setup and health**
  says exactly why: out of date, or from a different SideStore or Apple ID.
- **The certificate check works with SideStore's certificates on iOS 27.** Helix compared them with Apple's reader,
  which can't open the format SideStore saves them in, so it could never tell a stale certificate from a good one.
- **Setup reports** showed the app group permission as missing even when Helix had it.

### Improved

- **JIT Test connection says what went wrong.** When the connection breaks (for example "Broken pipe"), Helix now
  checks each step and tells you which one your phone refused: it can't be reached, it doesn't accept your pairing
  file, Developer Mode is off, or it refused the developer service. Each comes with the fix.
- **Install from URL** accepts pasted `helix://` and `livecontainer://` install links.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.17

More memory for heavy games, if your Apple ID allows it.

### Added

- **Two more memory permissions.** Helix now also asks iOS for **Extended virtual addressing** and the
  **Increased debugging memory limit** (the one JIT games run under). iOS only grants them if they're turned on for
  Helix's App ID, for example with iRAM+, and Helix is reinstalled afterwards. Nothing changes if they aren't.
  Check which ones you have in **Settings → Device and memory → Memory permissions**.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.16

Safer installs, backups and save restores.

### Fixed

- **Save restores are all-or-nothing.** Helix now copies your current data first, and if that copy can't be made,
  nothing is changed. The restored data is put in place in one step, so a problem part-way leaves your saves exactly
  as they were, and if Helix is closed mid-restore it puts your data back next time it opens.
- **Undoing a restore always works.** Restoring an older "before restore" copy could delete that very copy part-way
  through, and two restores in the same second could skip the safety copy.
- **Restoring from a game's card** now keeps a copy of your current data too, like Save history does.
- **Games that use a shared data folder:** backups, restores and Open data folder used the wrong folder for them.
- **Safer unpacking.** IPAs, ZIPs and backups can no longer put files outside the folder they're unpacked into, and
  a damaged or incomplete backup is reported instead of being half-restored.
- **Clearer certificate check.** If Helix can't load its signing component, Setup and health now says so (reinstall
  Helix) instead of blaming the certificate's password.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.15

A friendlier first-time setup, and the Helix Discord one tap away.

### New

- **Get started guide, reworked.** Step 1 now imports your SideStore certificate right from the guide: tap
  **Import from SideStore**, SideStore opens for a moment and sends you back. Each step ticks itself off as you finish
  it, and if Helix wasn't installed quite right, the guide says so at the top.
- **The guide comes back until the certificate is in.** If you close it without importing, it opens again next time
  you start Helix, so nobody gets stuck on "games won't open".
- **Need help?** The end of the guide has **Copy report**: paste it in #install-help on the Helix Discord. It leaves
  out your device ID, team ID and Apple ID.
- **Redo first-time setup** in **Settings → Advanced** opens the guide again from the start.
- **Join the Helix Discord** in **Settings → About**, for help, update news and requests.

### Changed

- **Setup and health:** the certificate fix button is now **Import from SideStore** and works the same way as the
  guide's.

### Fixed

- The Helix icon in the SideStore source no longer has white corners.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.14

Easier certificate setup, and clearer certificate checks.

### Changed

- **The certificate is easy to find.** Settings now has its own **SideStore certificate** section near the top, always
  visible: **Import Certificate From SideStore** is the first row. It used to be hidden inside Advanced.

### Fixed

- **"Expired or revoked" when it wasn't.** Setup and health now says exactly what's wrong with the SideStore
  certificate: revoked by Apple, expired (with the date), a password that doesn't open it, a certificate from a
  different Apple ID or SideStore than the one that installed Helix, or a check that simply couldn't reach Apple
  (shown as a warning with the reason, not a failure).
- **Share report** now includes a short certificate line (whether it opens with its password and matches the
  SideStore that installed Helix), with no IDs in it, so certificate problems can be sorted out quickly.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.12

A small update: Helix's links now point to its new home on GitHub.

### Fixed

- **Settings → About** opens Helix's GitHub page again (github.com/E5N97/helix). In 2.0.11 it went to an old
  address and showed "not found".

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. If you added the Helix source in SideStore, the update shows up
there.

---

## Helix 2.0.11

Better keyboard support, redesigned App settings, and a big tidy-up underneath ahead of Helix going public.

### New

- **Magic Keyboard, properly.** Shown by name next to HELIX with a small Apple logo (other keyboards get a plain
  keyboard glyph). **Tab** and **⇧ Tab** switch between Library and Settings. Hints show real keycaps, clearer on
  the Library screen.
- **App settings, redesigned** in the iOS Settings style: Storage, Data folders (the one in use is marked), Launch,
  Privacy (Lock App, Hide App) and an Advanced section for compatibility options and Force re-sign. Works with a
  controller and keyboard like the rest of Helix.
- **A tidier game card.** Everything under the stats is now in small, clearly named groups: Launch, JIT, While
  playing, Saves and data, Library and Troubleshooting, with Uninstall on its own at the bottom.

### Fixed

- Pressing **Return** in Settings now opens the row that's highlighted, not a different one.
- The Return keycap on the Play button was too dark to read.
- A black bar beside the notch on Licences and other Settings pages in landscape.
- Opening a game's card could crash Helix on iPhone.

### Under the hood

- Helix's screens and services now use Helix's own game type, with LiveContainer's engine underneath.
- New **Helix Core** package with automated tests (versions, source updates, storage, focus movement, play history),
  run before every release build.
- Fewer changes inside LiveContainer's own files, so future LiveContainer updates merge cleanly.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

## Helix 2.0

A new look and a new core: games as cartridges, floating game windows, a controller and keyboard that reach every
screen, themes, widgets and a controller test.

### New

- **Games as cartridges.** Cover Flow and the portrait shelves show each game as a cartridge tinted from its art.
  Pressing Play (touch, mouse, Return or controller) drops it into the slot with a haptic click; updates double-click,
  removals unclick.
- **Helix windows.** Run games in windows over Helix, several at once: move, resize, full screen, minimise to a dock
  you can drag anywhere, shrink with a double tap, or stand up on either side. Choose **Open in** on a game's card:
  Full screen, Helix window, or (iPad) its own iPadOS window. Games using built-in JIT always open full screen.
- **Controller and keyboard everywhere.** Settings, every panel, game cards, App settings and sheets can all be used
  with a controller or Magic Keyboard: move with the D-pad, stick or arrows, press ✕ / A or Return to select, flip a
  switch or change a choice, ○ / B or Escape to go back, **L1 / R1** or **[ ]** to switch between Library and
  Settings. A hint bar shows your controller's own buttons.
- **Your controller by name** next to the HELIX wordmark, with its logo.
- **Controller test** (Settings → Controllers). Draws the controller you have (DualSense, Backbone, Xbox or generic)
  and lights it up as you press; ticks off all 18 inputs, traces each stick's reach, shows trigger pressure. Hold
  ○ / B for a second to leave.
- **Themes.** Eight colour themes with a moving backdrop and light sweeps; **Motion effects** turns the movement off.
- **iOS-style Settings**, rebuilt in Helix's colours.
- **LocalDevVPN check.** Before a game with built-in JIT starts, Helix checks the VPN is connected, and offers **Open
  LocalDevVPN** or **Play anyway** if not. Settings → JIT and the game's card show the VPN state.
- **Widgets.** Small, medium and large Home Screen widgets in your theme (last game with Play, the week as a chart,
  your streak, days until Helix needs refreshing) and Lock Screen widgets.
- **Storage.** Saved data left behind by removed games is listed with its size and a delete button. Tapping a game
  shows its own page, in Helix's style, with uninstall (keep or delete data).

### Fixed

- The performance overlay now works for games in Helix windows.
- Widget icons no longer go blank on tinted and clear Home Screens.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. Helix windows use the helper extension, so keep extensions.

---

## Helix 1.9

A big one: get JIT back without relaunching, a performance overlay, update alerts and a Home Screen widget.

### New

- **Re-enable JIT in place.** When you leave a game for a while, iOS pauses Helix's JIT helper, and after a few
  minutes the game can lose JIT. Coming back, Helix tells you ("JIT dropped"); hold **L3 + R3** for 5 seconds on a
  controller, or press **⌘J** (or **⌃J**) on a keyboard, and JIT is back without relaunching. A Liquid Glass bubble
  confirms each step. Don't need ⌘J? Turn off **Keyboard shortcut (⌘J)** in Settings → JIT.
- **Reconnect automatically** (Settings → JIT, off by default). Helix reconnects by itself the moment you're back.
  Off by default so games that hold JIT fine are never touched.
- **Performance overlay.** Turn it on from a game's card: FPS, GPU busy %, CPU, memory and heat in a small glass
  bubble. **Customise overlay** picks the stats, the position (four corners, top middle, bottom middle) and clear
  or frosted glass. Tap the bubble to shrink it to one number; tap again to expand.
- **Update alerts.** Helix checks the sources you've added (Settings → Sources) for newer versions of your apps.
  Games with an update get a badge, and their card offers a one-tap **Update** that keeps your saves.
- **Home Screen widget.** *Recent games*: small shows your last game, medium your latest four, with play time this
  week and in total. Tap a game to launch it.
- **JIT log** now shows what the game did too (lines starting "Game:"), such as going to the background, a shortcut
  being pressed, or a reconnect.

### Fixed

- **Keyboard and mouse work in games again** (Helix 1.9.7 broke them in some games, such as BCD's keyboard and
  Kronos's mouse). iOS tells a game once that a keyboard, mouse or controller is connected, and Helix's L3 + R3
  shortcut made it do that before the game was listening. Helix now waits for the game to find its controller.
- A paused JIT helper is woken instead of replaced. Replacing it ended the session that was still giving the game
  JIT, and the new helper was refused until the device let go.
- "JIT on" only shows when the debugger really attached.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. To add the widget, long-press the Home Screen, tap **Edit → Add
Widget** and search for Helix.

---

### Helix 1.6.8

Sharper app icons.

### Fixed

- **Icons looked soft, especially on iPad.** Helix rendered each app's icon at Home Screen size (120-180 pixels)
  and then stretched it up to about 420 pixels in Cover Flow. Icons are now rendered at about 530 pixels from the
  app's full-size artwork, so they stay crisp on the big Cover Flow cards. Existing icons are redone the first
  time each app is shown. Custom covers you've set are unchanged.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.6.7

JIT built into Helix, no StikDebug needed, now working with apps that reserve a lot of memory.

### New since 1.5.0

- **Built-in JIT.** Helix turns on JIT itself, so you can delete StikDebug and get its SideStore slot back. Games
  that need JIT still launch full screen: Helix's helper runs invisibly in the background as the debugger. Needs
  LocalDevVPN (free on the App Store) connected.
- **Pair without a computer.** In **Settings → JIT**, tap **Pair this device**, then go to
  *Settings → Privacy & Security → scroll to the bottom → Developer Mode → Pair with Helix* and type the code
  Helix shows. Importing a pairing file from StikDebug or SideStore still works.
- **Games that bring their own JIT script** (like Henge) work with built-in JIT, and a game's own "enable JIT"
  option re-attaches in place. Its **JIT script** setting shows **App's own**.
- **Choose JIT per game.** **JIT via** on a game's card picks **Built-in** or **StikDebug** for that game alone.
  Turn off **Built-in JIT** in Settings to use StikDebug everywhere, as before.
- **"JIT on" bubble.** A small Liquid Glass bubble shows "*Game* · JIT on" when JIT attaches.
- **Magic Keyboard.** Arrow keys move through your Library, Return plays, Space opens the card and Escape goes
  back.
- **iPad layout.** In landscape, Cover Flow has bigger art, a backdrop tinted from the game, and full-size Play
  and Details buttons.
- **JIT log** in Settings → JIT, with a Copy button.

If a game drops JIT after sitting idle for a while, relaunch it from Helix.

### Fixed in 1.6.7

- **JIT for apps that reserve a lot of memory (Henge, Kronos).** When an app's JIT region was placed above
  64 GB in its address space, built-in JIT wrote its preparation to the wrong addresses (the top digit of the
  address was dropped), so the region looked ready but crashed when used. Every page is now prepared at its
  real address, and any page that fails shows in the JIT log.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. Built-in JIT uses the helper extension, so keep extensions.

---

### Helix 1.6.6

### Changed

- **Removed the in-game JIT button.** Games handle touches themselves, so the button never received taps. To
  get JIT back after a game drops it, relaunch the game from Helix. The "*Game* · JIT on" bubble stays.

---

### Helix 1.6.5

Re-enable JIT without restarting the game.

### New

- **JIT button in games.** Turn on **Settings → JIT → JIT button in games** for a small Liquid Glass bolt button
  over games launched with built-in JIT. Tap it and choose **Re-enable JIT** if a game drops JIT after a while.
  Helix re-attaches to the running game, with no restart. Drag the button to either edge, or hide it until the
  next launch.
- **A game's own "enable JIT" works in place.** When a game uses its built-in option to ask StikDebug for JIT,
  Helix now re-attaches built-in JIT to the running game instead of relaunching it. It only relaunches when the
  helper is still attached and the game ignored it.
- A "*Game* · JIT on" bubble confirms each re-attach, once the debugger is actually attached.

---

### Helix 1.6.4

Built-in JIT now runs a game's own JIT script.

### New

- **Games that bring their own JIT script.** Some games, like Henge, ask StikDebug for JIT and send their own
  script with the request. Helix now catches that request, saves the script for the game, and relaunches it with
  built-in JIT running that script, with no StikDebug needed. From then on the game's **JIT script** setting
  shows **App's own** and its launches use it automatically.
- Games can still see StikDebug as available once built-in JIT is set up, so their StikDebug option keeps
  working after you delete StikDebug.

---

### Helix 1.6.3

Per-game JIT choice, a "JIT on" bubble, and a tidier helper.

### New

- **Choose JIT per game.** On a game's card, **JIT via** picks **Built-in** or **StikDebug** for that game alone,
  for games that get on better with StikDebug. Everything else stays on built-in.
- **"JIT on" bubble.** When built-in JIT attaches, a small Liquid Glass bubble shows "*Game* · JIT on" at the
  bottom of the game for a couple of seconds.

### Fixed

- When a game closed while built-in JIT was still attached, the helper kept running in the background. It now
  stops as soon as the game closes.

---

### Helix 1.6.2

Steadier built-in JIT.

### Fixed

- **JIT could stop partway through a launch.** iOS paused Helix's JIT helper whenever the game stopped being the
  active app (another window focused on iPad, an alert, Control Centre), which could leave a game without JIT.
  The helper now keeps running until the game is done with it.
- The JIT log notes every few seconds that the helper is still attached, so a stalled launch is easy to tell
  apart from a game that's still setting up.

---

### Helix 1.6.1

A simpler Settings → JIT.

### Changed

- **Clearer pairing.** Settings → JIT now starts with the steps to pair this device:
  *Settings → Privacy & Security → scroll to the bottom → Developer Mode → Pair with Helix*, then type the code.
  While pairing, an **Open Settings** button takes you there, and the code shows large.
- **Ready in one go.** After pairing, Helix checks the connection straight away, so there's no separate test.
- **Less clutter.** Once paired, the screen shows one "Paired" line. Pairing files and the JIT log are folded
  away until you need them.
- **StikDebug as a fallback.** Turn off **Built-in JIT** to use StikDebug instead, as before.

### Fixed

- The JIT log no longer shows a harmless "Interrupt failed" line after a session ends.

---

### Helix 1.6.0

JIT built into Helix, no StikDebug needed. Games still launch full screen. Plus Magic Keyboard support and a roomier iPad layout.

### New

- **Built-in JIT.** Helix turns on JIT itself, so you can delete StikDebug and get its SideStore slot back. Games
  that need JIT launch full screen as usual: Helix's helper runs invisibly in the background as the debugger.
  Needs LocalDevVPN (free on the App Store) connected.
- **Pair without a computer.** In **Settings → JIT**, tap **Pair this device**, then in Settings go to
  **Privacy & Security → Developer Mode → Pair with Helix** and enter the code Helix shows. You can also import a
  pairing file from StikDebug or SideStore instead.
- **Magic Keyboard.** Arrow keys move through your Library, Return plays, Space opens the card and Escape goes
  back. Hold an arrow to keep moving. Key hints appear while a keyboard is connected.
- **iPad layout.** In landscape on iPad, Cover Flow has bigger art, a backdrop tinted from the game, and the
  name, details and full-size Play and Details buttons underneath.
- **JIT log.** Settings → JIT shows what happened the last time JIT was turned on, with a Copy button, for when
  something goes wrong.

### Changed

- Setup and health, and the setup guide, now point to built-in JIT instead of StikDebug. StikDebug still works if
  you turn built-in JIT off.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. Built-in JIT uses the helper extension, so keep extensions.

---

### Helix 1.5.0

The latest LiveContainer improvements, merged into Helix, plus a sturdier install for games with app extensions.

### New

- **Helper process support.** A per-app toggle (**App Settings → Helper process support**) for games and apps
  that start helper processes. Off by default.
- **Fix background tasks.** A per-app toggle on iOS 26 and later (**App Settings → Advanced**) for apps that
  schedule background tasks. Off by default.
- **Launch App shortcut** rebuilt on the newer Shortcuts system, with better handling of the app link.

### Fixed

- **A broken or still-encrypted app extension no longer stops a game installing or updating.** Helix skips that
  extension and carries on, which is common with decrypted IPAs.
- Upstream fixes to multitask launching, shared settings and app folder names.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay. Existing games aren't re-patched.

---

### Helix 1.4.4

Use a controller on a game's card, and hints that show your controller's own buttons.

### New

- **Controller on the game card.** A plays, B goes back, and left/right steps to the previous or next game
  without closing the card.
- **Clearer controller hints.** Hints show the buttons as printed on your controller (A on Xbox, Cross on
  PlayStation, and the Nintendo layout if you chose it), larger and brighter. They appear in the Library,
  Cover Flow and the card, and only while a controller is connected.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.4.3

Steadier analog stick navigation, plus everything from 1.4.2: a Liquid Glass icon, the real days left from
SideStore, a dismissable expiry banner, and fixes for duplicate apps and search.

### Fixed

- **The analog stick could bounce the selection back.** Releasing the stick let it spring past centre, which read
  as a short push the other way. The stick now needs a firm push, re-arms only once it's back near centre, and
  ignores that spring-back, so it moves one step like the D-pad.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.4.2

A Liquid Glass icon, an expiry countdown you can trust, and fixes for duplicate apps and search.

### New

- **Liquid Glass app icon.** The helix is now a layered icon that iOS renders in glass, with light, dark, clear and
  tinted versions. The strands weave over and under each other.
- **Dismiss the expiry banner.** The "Helix expires soon" banner has a close button. It stays away until Helix is
  refreshed or there's less than a day left.

### Fixed

- **Wrong days left after refreshing in SideStore.** SideStore refreshes Helix by installing a new profile without
  reinstalling the app, so Helix kept counting down from the day it was installed. It now reads the real date from
  SideStore, so the banner, Settings, Health and reminders agree with SideStore after a refresh.
- **A second copy of an app could vanish.** Two installs of the same app (same bundle ID) clashed, so one hid or
  showed in the wrong place depending on the sort. Each copy now shows on its own, labelled with its version and
  install date.
- **Tapping the search field opened a game.** The tap went through to the artwork behind it. The field now takes the
  tap, opens ready to type, has a clear button and pushes the artwork down. Search also matches version and folder,
  so you can find a specific copy.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.4.1

Update games in place, see what an install is doing, and a header that doesn't send taps to the wrong place.

### New

- **Update a game from its card.** The new round button beside the gear on a game's card lets you pick a newer IPA.
  Helix installs it into the same slot: no duplicate, and the game keeps its saves, settings, JIT and tweak choices,
  launch options, collection, cover art and favourite. If the IPA turns out to be a different app, Helix asks first.
  A Save history copy is taken before the update.
- **Install progress.** Installing or updating shows a card with what's happening (unpacking, checking, signing,
  finishing), a real percentage where Helix knows it and a moving bar where it doesn't, then a clear finish or
  failure.

### Fixed

- **Pressing Settings could open the game card.** Taps that just missed a header button went through to the game
  artwork behind it. The header now catches them, and the Library and Settings tabs are easier to hit.
- **Replacing an app is safer.** The old copy is kept until the new one is fully in place, so a failed update leaves
  the game as it was.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.4

Helix now looks after your games while they run: it records how they use the device, explains crashes and memory
kills, keeps a history of your saves, and gets out of the way when you press Play.

### New

- **Usage (Settings → Usage).** For each app: time played, battery drain per hour, peak temperature, how much of the
  time it ran warm, and its lowest free memory, compared side by side. The card shows a short summary too. It samples
  once a minute in the background, so it costs next to nothing, and you can turn it off in Settings.
- **Crashes and memory kills explained.** If a game crashes, or iOS closes it for using too much memory, Helix tells you
  the next time you open it ("iOS closed Hercules for memory") and adds it to that app's launch log. Closing a game
  yourself from the app switcher doesn't count.
- **Save history.** Before a game starts (at most every 30 minutes) and before an update, Helix copies its save files.
  Copies are instant and take almost no space until the game changes its files. Roll back from the app's card, and
  export or import saves from the same screen. It rolls back files; it isn't an emulator save state and doesn't
  resume mid-game. Older zip backups appear there as "Older backup".
- **Launch options.** Per app: start in one of the languages it includes, add launch arguments, or set environment
  variables (handy for ports built with SDL).
- **Background re-signing.** When SideStore gives you a new certificate, Helix re-signs your apps quietly a few seconds
  after it opens, checking their frameworks as well as the main file, so pressing Play stays instant.

### Changed

- **Launches are more reliable.** Games opened from a Home Screen icon get 15 seconds to start instead of 3, so a slow
  cold start no longer drops you in the Library. A launch that never happened can't open a game later by surprise.
- **Helix draws the Library first** and runs its checks a moment later. Startup time now appears in Copy diagnostics.
- **The app card is grouped** into Play, Saves and data, and App, instead of one long list.
- **Before-update backups are instant copies** instead of zip files.

### Fixed

- Usage stopped recording about a minute into a full-screen game. It now records the whole session, from inside the
  game's own process.

### Updating

Install `Helix.ipa` over the old one in SideStore (**My Apps → +**) and choose **Keep App Extensions (Use Main
Profile)**. Your apps, data and certificate stay.

---

### Helix 1.3.1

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
