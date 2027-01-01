# HelixHub

HelixHub is this SideStore fork bundled inside Helix, with Helix's look and the fiddly parts automated.
Everything HelixHub adds lives in `SideStore/HelixHub/`. SideStore's own files are touched only by the one-line
hooks below, each marked `// HelixHub`, so updates from SideStore can be merged with few conflicts.

## Hooks in SideStore's files

| File | Hook | Why |
| --- | --- | --- |
| `AltStore/AppDelegate.swift` | `HelixHub.applyManagedDefaults()` at launch | Turns off server rotation, skips SideStore's onboarding, picks up Helix's pairing file |
| `AltStore/LaunchViewController.swift` | splash, root view, post-launch prompts (3 lines) | Shows HelixHub's screens instead of SideStore's tab bar |
| `SideStore/Core/Anisette/AnisetteProvider.swift` | `fetch` hands over to `HelixHubAnisette.fetch` | Automatic server choice, header sync, adi.pb resets, on-device fallback |
| `SideStore/Core/Anisette/AnisetteConfigManager.swift` | client info passes through `HelixHubClientInfo.sanitize` | Apple's 503 for `macOS;` in X-Mme-Client-Info (SideStore issue #1745) |
| `SideStore/Core/Anisette/AnisetteConfigManager.swift` | anisette identifier and adi.pb read and written through `HelixHubDeviceKeychain` (4 lines) | SideStore's keychain items sync through iCloud, so two devices on one account shared one identity and kept replacing each other's |
| `SideStore/DeepLinks/URLHandler.swift` | `HelixHub.handle(url)` first | `helix://hub/refresh` from Helix's widget, Lock Screen control and links |
| `SideStore/Core/Auth/AuthManager.swift` | sign-in request wrapped in `HelixHubSignInRecovery.run`; HelixHub's sign-in handler | Retries 503, -29004 and provisioning errors with fixes; HelixHub's sign-in screen; device registration errors go to the VPN fix instead of SideStore's alert |
| `SideStore/Core/Auth/AuthManager.swift` | adsid and Xcode token read and written through `HelixHubDeviceKeychain`; sign-out clears them (7 lines) | Apple's sign-in token belongs to the identity it was made with; synced through iCloud, one device signing in ended the other's session ("Your session has expired") |
| `Dependencies/minimuxer/DeviceGateway/Package.swift` | `IDevice` binary target is a local build (idevice v0.1.68-ss-3e55c84 plus `helixhub-patches/idevice-misagent-status.patch`) | iOS 27.2 refuses some profiles with a negative misagent status; idevice reported only "install Status is not an unsigned integer", so nobody could see why |

Find them all with `git grep -n "// HelixHub"` (and `git -C Dependencies/minimuxer grep -n HelixHub`).

### The patched idevice

Build it on a Mac with Rust's `aarch64-apple-ios` target: fetch SideStore/idevice at `3e55c84` into
`../.helix-build/idevice-src`, apply `helixhub-patches/idevice-misagent-status.patch`, run
`cargo build --release --target aarch64-apple-ios --features obfuscate` in `ffi` (with the iPhone SDK in
`BINDGEN_EXTRA_CLANG_ARGS`, as idevice's justfile does), then `xcodebuild -create-xcframework` with that library
for `ios-arm64` and the release's own libraries for the other slices, into
`../.helix-build/idevice-xcframework/IDevice.xcframework`. The header is unchanged.

## Merging SideStore updates

```bash
git fetch sidestore
git merge sidestore/develop
git grep -n "// HelixHub"   # check every hook survived
```

If a hooked line changed upstream, keep SideStore's new line and put the hook back on it.

## What HelixHub automates

- **503 at sign-in**: Apple turns away some spellings of the OS name in `X-Mme-Client-Info`. HelixHub asks
  `gsa.apple.com` which spelling gets through (a junk request with no account) and uses it everywhere.
- **Server rotation**: off. HelixHub stays on the server that worked and only moves when it fails.
- **Remote Server Sync / save as overrides**: done automatically the first time a server is used.
- **Reset adi.pb**: done once when Apple refuses the provisioning (-22410, -45063, -45061, -29003, -22441),
  and when the source changes, never routinely.
- **On-device anisette**: used as a fallback when servers fail, and the other way round.
- **-29004 "possible environment mismatch"** (since December 2026 Apple refuses some generated identities
  before checking the password): HelixHub retries with a fresh identity, up to 6 times.
- **Each device its own Mac**: the anisette identity and Apple's sign-in token stay on the device
  (`HelixHubDeviceKeychain`), so an iPhone and iPad on one iCloud account don't undo each other. When Apple says
  "Your session has expired", HelixHub signs in again with the saved password and refreshes.
- **Refused profiles**: iOS's misagent code (0xE80080xx) is kept and explained (banned Apple ID, 3-app limit,
  device not registered, expired); a refused profile never sends the helper off restarting the connection.
- **Pairing file**: shared with Helix's built-in JIT in both directions; a new one dropped into Helix's
  Documents folder is picked up by itself.
- **VPN**: HelixHub sets SideStore up for the loopback (`useLocalVPN`, peer 10.7.0.1) and runs em_proxy itself
  when WireGuard's Helix tunnel is on (an interface at 10.7.0.10); LocalDevVPN needs nothing. The VPN screen adds
  the Helix tunnel to WireGuard.
- **Helper ("Check everything")**: before signing in, refreshing or installing, `HelixHubDoctor` checks the
  internet, Apple's sign-in, the sign-in server, the pairing file, the VPN, the connection to the iPhone and the
  account, fixes what it can and asks only for what it can't. A failure is diagnosed and retried once.
- **Standalone SideStore**: it shares Helix's app group, so its database is HelixHub's too. HelixHub never lists
  or refreshes SideStore's own record (that would reinstall SideStore) and marks it inactive so it doesn't hold
  an app slot. Never use SideStore's deactivate for an app that's gone: it installs SideBackup to back it up.
- **Installing**: every install asks "Play inside Helix" (no app slot; an .ipa goes to Helix's
  `Documents/To Install`) or "Install as its own app" (SideStore's install pipeline; Helix always holds one of
  the free account's 3 slots). HelixHub's "Remove from iPhone" removes the app and its profiles directly.
- **Offloading**: SideStore's own deactivate/activate (SideBackup backs the data up), only for apps HelixHub
  installed. "Remove from iPhone" removes the app directly and deletes its record.
- **App IDs**: the App ID line lists each ID with the app or extension it belongs to and when it frees up.
- **Appearance**: theme (Helix's or HelixHub's own), accent colour, moving light, Liquid Glass (shared with Helix).
- **Controller and keyboard**: `HelixHubFocus`. Every `HelixHubPressStyle` button is reachable; sheets declare a
  layer; the hosting controller stays first responder for hardware keys; hints show the controller's own symbols.
- **Widget, Shortcuts**: `HelixHubWidgetFeed` writes `Helix/Widget/hub.json` for Helix's widget. Shortcuts' "Refresh
  All Apps" is LiveContainer's own (it runs HelixHub in a LiveProcess).
- **Helix's certificate**: Helix reads the one HelixHub signs with from the keychain (service
  `com.E5N97.helix`), so there's no import step.
- **Helix's source** is not in the recommended list: its IPA has no HelixHub inside and would replace the bundle.

## Building into Helix

HelixHub is bundled the way LiveContainer bundles SideStore: `SideStore.app` becomes
`Helix.app/Frameworks/SideStoreApp.framework`, with its executable converted to a dylib and
`LCAppInfo.plist` added. Helix shows a bubble in its top bar that opens HelixHub; HelixHub's "Helix"
bubble goes back.
