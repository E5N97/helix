# HelixHub source

This branch is the complete source of **HelixHub**, the built-in app installer in the Helix + HelixHub beta builds.
HelixHub is a fork of [SideStore](https://github.com/SideStore/SideStore) (by way of
[LiveContainer/SideStore](https://github.com/LiveContainer/SideStore), branch `LiveContainerSupport`, commit
`6c257acf`), released under the same licence, the GNU AGPL v3 (see `LICENSE`).

- HelixHub's own code is in `SideStore/HelixHub/`. Changes to upstream files are one-line hooks marked
  `// HelixHub`, listed in `HELIXHUB.md`.
- `Dependencies/SideSign` is [SideSign](https://github.com/SideStore/SideSign) with HelixHub's Apple sign-in fixes
  (-20970 and -29004, December 2026; -20970 again, January 2027) included as plain files rather than a submodule.
- `Dependencies/minimuxer` is the upstream submodule, with `helixhub-patches/minimuxer-local-idevice.patch`
  applied: it links a local build of [idevice](https://github.com/SideStore/idevice) `v0.1.68-ss-3e55c84` with
  `helixhub-patches/idevice-misagent-status.patch` applied, so iOS's reason for refusing a provisioning profile
  isn't lost. `HELIXHUB.md` ("The patched idevice") says how to build it.

Helix itself is on the `helixhub` branch of this repository; the bundled IPA is built from both.
