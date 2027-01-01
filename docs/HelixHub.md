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
Apple turns away most new identities that don't carry a Mac serial number (error -29004). HelixHub gives each new
identity one, so Apple usually accepts the first.

You only tap **Sign in** once. While it says **"Getting Apple to accept this device…"**, HelixHub is trying new
identities, a few seconds apart. When Apple accepts one, HelixHub keeps it for good, so later sign-ins and refreshes
don't go through this again. It only happens the first time on each device. Each device keeps its own identity,
even when your iPhone and iPad use the same iCloud account.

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
| **-20970** "account information was entered incorrectly", or **"Apple refused how HelixHub signs in"** | Apple changed which sign-in details it accepts (25 December 2026, and again on 1 January 2027). It isn't your password. This beta has the fix for both. | Download the beta again and sign in. If you still see it on the latest download, report it. |
| **"Sign in again on this device"**, or "Your session has expired" | Apple ended this device's sign-in, usually because you signed in on another device with an older download. | Nothing, usually: when a refresh hits this, HelixHub signs in again by itself with your saved password (Apple may send a code). Otherwise tap **Sign in**. |
| **"iOS refused the app's new profile"**, or "install Status is not an unsigned integer" in Copy details | iOS turned down the new provisioning profile for an app. Older downloads couldn't say why; this one shows iOS's code (0xE80080…) and what it means. | Follow what the message says. **0xE8008024** means Apple has stopped that Apple ID from signing apps (other tools and Xcode see the same; another Apple ID works). For any other code, tap **Copy details** and report it. |
| **"There was a bad response from the server"** in Copy details | A sign-in server didn't answer properly. | Nothing. HelixHub moves to the next server, including iloader's. Before Apple sets up a new identity, HelixHub checks the server is ready, and skips it if not. |
| **"Apple is busy"**, or **"Apple SPIM endpoint returned HTTP 503"** in Copy details | Apple sets up each sign-in identity only once, and refuses to set up the same one again soon after (503). HelixHub moves to a new identity by itself; you see this only if Apple refused that one too, which means Apple's service really is busy. | Wait the few minutes it shows (HelixHub pauses by itself), then try again. If the first lines of **Copy details** don't mention "serial number", you have an older download: download the beta again. |
| Signed in on one device, and your other device on the same iCloud account keeps asking you to sign in, or both fail | Older downloads shared one sign-in identity and Apple's sign-in token between devices on the same iCloud account, so each replaced the other's. | Download the beta again and install it on both. Sign in once on each, one device at a time. Each then keeps its own. Signing **out** on one still signs the other out, as your Apple Account is saved for both. |
| **"SideBackup could not start"** when offloading | An early test build couldn't back up the app. Fixed in this beta. | If an app got stuck, find it in HelixHub: tap **Refresh** on it, or **Turn on** if it's under Offloaded. Its data is still on the device. |
| Can't reach the device / pairing problems | The VPN is off, or the pairing file is missing or out of date. HelixHub only asks for a new pairing file if the iPhone refuses it twice, with the connection started afresh in between. | Run **Check everything** in HelixHub. Turn on WireGuard's Helix tunnel (or LocalDevVPN). If it still asks, close Helix fully, open it again and try once more; if it asks again, make a new pairing file ([above](#pairing-file)). |
| The widget's **Refresh** button does nothing | Older downloads. | Download the beta again. Any HelixHub widget or the Lock Screen control opens HelixHub and refreshes: iOS only lets HelixHub talk to your iPhone while it's open. |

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
