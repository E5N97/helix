# HelixHub (beta)

HelixHub is SideStore, stripped down and built into Helix. It signs and refreshes your apps without a separate
SideStore app. Open it from the **HelixHub bubble** in Helix's top bar and tap back to return to your games.

> [!WARNING]
> **This is a beta.** It's a separate [GitHub pre-release](https://github.com/E5N97/helix/releases/tag/helixhub-beta),
> not the normal Helix release, and it isn't in the Helix SideStore source. Expect rough edges and
> [tell us what goes wrong](#reporting-a-problem).

- [Install](#install)
- [First sign-in](#first-sign-in)
- [Pairing file](#pairing-file)
- [Errors you may see](#errors-you-may-see)
- [Reporting a problem](#reporting-a-problem)

## Install

The beta is one app: **Helix, with HelixHub inside**. You don't need SideStore on the device. If you have it,
HelixHub frees its app slot by itself once you delete it.

1. Back up anything you care about first: **Helix → Settings → Backups**. Deleting Helix deletes every game and save
   inside it.
2. Download `Helix-HelixHub-beta.ipa` from the
   [pre-release](https://github.com/E5N97/helix/releases/tag/helixhub-beta).
3. On a computer, open [iloader](https://github.com/nab138/iloader), sign in with your Apple Account, connect your
   iPhone or iPad and install the IPA with iloader's option for your own IPA file.
4. Open Helix, tap the HelixHub bubble and sign in with the same Apple Account.

From then on, HelixHub refreshes Helix and your other apps on the device. You don't need the computer again until you
need a new pairing file.

## First sign-in

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/helixhub-signin-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/helixhub-signin-light.svg">
  <img src="assets/helixhub-signin-dark.svg" width="900" alt="How HelixHub signs in: you tap Sign in once; the sign-in helper gets an identity ready; Apple checks it. If Apple accepts it, HelixHub keeps it for good. If Apple refuses it with -29004, HelixHub makes a new one 8 seconds later, up to 4 in one sign-in, then pauses for about an hour.">
</picture>

To sign in, every sideloading tool shows Apple a made-up Mac, called a **sign-in identity**. Since December 2026
Apple turns some new identities away (error -29004), and which ones it accepts looks random from outside.

You only tap **Sign in** once. While it says **"Getting Apple to accept this device…"**, HelixHub is trying new
identities, a few seconds apart. When Apple accepts one, HelixHub keeps it for good, so later sign-ins and refreshes
don't go through this again. It only happens the first time on each device.

## Pairing file

HelixHub needs your device's **pairing file** to install and refresh apps. Helix's built-in JIT uses the same file, so
you only set it up once, for both.

**Already set up JIT in Helix?** Then there's nothing to do: HelixHub uses Helix's pairing file by itself.

**Otherwise, make one on a computer:**

1. On the computer, make a pairing file with [idevice_pair](https://github.com/jkcoxson/idevice_pair): connect the
   iPhone or iPad with a cable, tap **Trust** on the device, then save the pairing file and tap **Validate**.
2. Copy the file to **Helix** on the device, in any of these ways:
   - **Mac:** in Finder, select the device, open the **Files** tab and drag the file onto **Helix**.
   - **Windows:** in the Apple Devices app (or iTunes), open the device's **Files** / **File Sharing** and add the
     file to **Helix**.
   - **On the device:** AirDrop or save the file to Files, then move it to **Files → On My iPhone (or iPad) → Helix**.
     It has to be at the top of the Helix folder, not in a subfolder.
3. Open HelixHub. It picks up the file and shares it with Helix's built-in JIT. A newer file you drop in later
   replaces the old one by itself.

HelixHub accepts files ending in `.mobiledevicepairing`, `.mobiledevicepair`, or a `.plist` with "pair" in its name.
Or import it in Helix: **Settings → JIT → Use a pairing file instead**.

> [!NOTE]
> iloader's "place pairing file" only knows SideStore and a few other apps, so it doesn't offer Helix. Use one of the
> ways above instead.

Keep the pairing file private: it lets apps talk to your device's developer services. Never post it.

## Errors you may see

| What you see | What it means | What to do |
| --- | --- | --- |
| **"Getting Apple to accept this device…"** | Apple refused a new sign-in identity (-29004). HelixHub is trying another, a few seconds apart. | Nothing. Wait for it to finish. |
| **"Give Apple a break"** | Apple refused several identities in a row. More tries straight away only make it stricter, so HelixHub pauses. | Wait the minutes it shows, then tap **Sign in** once. Your password isn't the problem. |
| **"Apple is turning sign-ins away"** after it used to work | Apple refused the identity it accepted before. Usually brief. | Try again in a few minutes. If it keeps happening for a day, tap **Start afresh** in **HelixHub → Settings → Sign-in helper**. |
| **-29004** "possible environment mismatch" | The same refusal, if shown as a raw error. | As above. Don't keep tapping Sign in. |
| **-20970** "account information was entered incorrectly" | Apple's sign-in change of 25 December 2026. This beta has the fix. | Check you're on the HelixHub beta. If your password really is right and you still see it, report it. |
| **"There was a bad response from the server"** in Copy details | A sign-in server didn't answer properly. | Nothing. HelixHub moves to the next server, including iloader's. |
| **"Apple is busy"**, or **"Apple SPIM endpoint returned HTTP 503"** in Copy details | Apple's own sign-in service is busy. Every sign-in server goes through it, so another server can't help. HelixHub first checks whether Apple is turning away only this device's sign-in identity; if so, it moves to a new identity by itself and you won't see this. | Wait the few minutes it shows (HelixHub pauses by itself), then try again. If you see this for over an hour on a download from before the evening of 29 December, download the beta again: older builds didn't check, and kept asking with the identity Apple was refusing. |
| **"SideBackup could not start"** when offloading | An early test build couldn't back up the app. Fixed in this beta. | If an app got stuck, find it in HelixHub: tap **Refresh** on it, or **Turn on** if it's under Offloaded. Its data is still on the device. |
| Can't reach the device / pairing problems | The VPN is off, or the pairing file is missing or out of date. | Run **Check everything** in HelixHub. Turn on WireGuard's Helix tunnel (or LocalDevVPN). If the pairing file is refused, make a new one ([above](#pairing-file)). |

## Reporting a problem

Report it in **#install-help** on the [Helix Discord](https://discord.gg/vtvraWMEdE), starting with **[HelixHub]**, or
[open an issue](https://github.com/E5N97/helix/issues). Include:

- your **device** and **exact iOS version**
- **what happened**, and what you expected
- HelixHub's **Copy details** from the error, pasted as text. It leaves out your Apple Account, device ID and team ID.

Never post your Apple Account email or password, your UDID, your certificate or your pairing file.

## Source

HelixHub is a fork of [SideStore](https://github.com/SideStore/SideStore) under the GNU AGPL v3. Its full source,
including the sign-in fixes, is on the
[`helixhub-source`](https://github.com/E5N97/helix/tree/helixhub-source) branch, and the Helix side is on the
[`helixhub`](https://github.com/E5N97/helix/tree/helixhub) branch.
