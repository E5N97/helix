# Getting started with Helix

First time? This takes about five minutes. Do the steps in order and check the "you should see" line before moving
on. If a step doesn't look right, stop there and ask: see [Stuck?](#stuck) at the bottom.

## Before you start

You need:

- An **iPhone or iPad on iOS or iPadOS 27 or later**.
- **SideStore already working** with your Apple ID: you can open it and refresh an app. If you don't have it yet, set
  it up first with [SideStore's own guide](https://docs.sidestore.io). Helix can't be installed without it (or AltStore).
- **Your own games or apps** as `.ipa` files. Helix doesn't come with any.

> [!NOTE]
> **Try the HelixHub beta.** It builds SideStore into Helix as **HelixHub**, opened from a bubble in Helix's top bar,
> with sign-in fixes, a **Check everything** helper, app offloading and a countdown widget. It's a separate
> [pre-release](https://github.com/E5N97/helix/releases/tag/helixhub-beta), installed with iloader: follow the
> [HelixHub guide](HelixHub.md) instead of the steps below. For the normal release, follow the steps below with
> SideStore as usual.

## 1. Add the Helix source to SideStore

This is the easiest way to install Helix, and SideStore then tells you about every update.

1. Copy this address:

   ```
   https://raw.githubusercontent.com/E5N97/helix/main/source.json
   ```

2. Open **SideStore** → **Sources** → **+**, paste the address and add it.

**You should see:** Helix listed in the source.

<details>
<summary>Rather install the IPA yourself?</summary>

Download `Helix.ipa` from [Releases](https://github.com/E5N97/helix/releases/latest) on your iPhone or iPad, then in
SideStore go to **My Apps** → **+** and choose it. Carry on from step 2's second line.
</details>

## 2. Install Helix

1. Tap **Get** (or **Free**) next to Helix in the source.
2. When SideStore asks about app extensions, choose **Keep App Extensions (Use Main Profile)**.
   This matters: it keeps Helix to one of your free App IDs and makes Helix windows work.

**You should see:** Helix on your Home Screen, and it opens.

## 3. Import your SideStore certificate

Games and apps inside Helix need this to run. It's the step people most often miss.

1. Open Helix. The **Get started** guide appears.
2. In step 1, tap **Import from SideStore**. SideStore opens for a moment and sends you back, and the step ticks itself
   off.

Closed the guide? It comes back next time you open Helix until the certificate is in. Or go to **Settings** and tap
**Import Certificate From SideStore** in the **SideStore certificate** section, or reopen the guide with
**Settings → Advanced → Redo first-time setup**.

**You should see:** in **Settings → Setup and health**, a green tick next to **SideStore certificate**.

If it says something else, it explains what's wrong (for example a certificate from a different SideStore, or one
Apple has revoked). Do what it says, or see [Stuck?](#stuck).

## 4. Add a game and play

1. Go to the **Library** and tap **+**.
2. Pick your game's `.ipa` from Files (or paste a link). Helix installs it.
3. Tap the game and press **Play**.

**You should see:** the game start. That's it: you're set up.

## 5. JIT (only if a game needs it)

Most games don't need JIT, so skip this unless a game tells you it does. Emulators usually do.

1. Install **WireGuard** (free on the App Store). In Helix: **Settings** → **JIT** → **Use WireGuard**, add the Helix
   tunnel, and turn it on in WireGuard. (Already have **LocalDevVPN**? That works too: just turn it on.)
2. In Helix: **Settings** → **JIT** → **Pair this device**, and follow the steps on screen.
3. On the game's card (long-press the game), switch on **Launch with JIT**, then press **Play**.

**You should see:** a small *JIT on* bubble when the game starts.

## 6. Play with friends (optional)

1. On both devices: **Settings** → **Play Together**, switch it on, and allow **Local Network** when iOS asks.
2. The host holds a game in the Library and chooses **Host Play Together**.
3. The friend taps **Join** under **Nearby** (same Wi-Fi), or under **Tailscale** for a friend on another network
   (both need the free Tailscale app on the same tailnet). The host taps **Accept**.

**You should see:** in a game that supports stream mode, the friend sees the host's game and plays as player 2,
without needing the game themselves. Both of you need the same Helix version.

## Updating

With the source added, updates appear in SideStore: update Helix there. Otherwise install the new IPA over the old one
and choose **Keep App Extensions (Use Main Profile)** again. Your games, saves and certificate stay either way.

### With the HelixHub beta

With the [HelixHub beta](HelixHub.md), refreshing and installing move inside Helix: tap the HelixHub bubble in
Helix's top bar.
Every install then asks whether to **play inside Helix** (no app slot used) or **install as its own app** (uses one of
your free account's 3 app slots; Helix always holds one). If something doesn't work, HelixHub's **Check everything**
looks at your internet, Apple's sign-in, the sign-in server, the pairing file, the VPN and the iPhone connection, and
fixes what it can. Its [pairing file steps](HelixHub.md#pairing-file) and
[errors you may see](HelixHub.md#errors-you-may-see) are in the HelixHub guide.

## Stuck?

1. In Helix, open **Settings → Setup and health**. It checks everything above and explains anything that's wrong.
2. Still stuck? Tap **Copy** there and paste it when you ask for help. It leaves out your device ID, team ID and
   Apple ID, so it's safe to share.
3. Ask in the [Helix Discord](https://discord.gg/vtvraWMEdE)'s **#install-help** channel, or open an
   [issue](https://github.com/E5N97/helix/issues).
