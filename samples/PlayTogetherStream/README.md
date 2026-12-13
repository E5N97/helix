# Play Together sample: stream mode

A tiny local-multiplayer game for trying Helix Play Together. Up to four coloured squares, one per
controller: move with the left stick, press A for a tone.

It shows everything [docs/PlayTogether.md](../../docs/PlayTogether.md) describes:

- **Level 0:** `Info.plist` declares `HelixPlayTogether` with mode `stream`. There's no networking
  code: Helix streams the Metal picture and the AudioQueue sound, and guests' controllers arrive as
  extra `GCController`s.
- **Seating:** `Seat()` in `main.m` seats each controller by its player number, not by the order
  controllers connect.
- **Level 1 (optional):** the host's Menu button pauses and resumes the stream with
  `HelixPlayStreamStop` / `HelixPlayStreamStart`, looked up with `dlsym`. The same build runs
  outside Helix.

## Build

```sh
./build.sh
```

This makes `build/PlaySample.ipa`, unsigned. Helix signs apps when you add them.

## Try it

1. Add `PlaySample.ipa` to Helix on the host device.
2. Turn on **Settings → Play Together (Beta)** on both devices.
3. On the host, hold **Play Sample** in the Library and choose **Host Play Together**.
4. On the guest, tap **Join** under Nearby (or Tailscale), then tap **Accept** on the host.

The guest's controller moves the blue square (player 2). The host's own controller moves the yellow
one, even if the guest's controller connected first.
