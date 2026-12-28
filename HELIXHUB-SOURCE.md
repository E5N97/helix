# HelixHub source

This branch is the complete source of **HelixHub**, the built-in app installer in the Helix + HelixHub beta builds.
HelixHub is a fork of [SideStore](https://github.com/SideStore/SideStore) (by way of
[LiveContainer/SideStore](https://github.com/LiveContainer/SideStore), branch `LiveContainerSupport`, commit
`6c257acf`), released under the same licence, the GNU AGPL v3 (see `LICENSE`).

- HelixHub's own code is in `SideStore/HelixHub/`. Changes to upstream files are one-line hooks marked
  `// HelixHub`, listed in `HELIXHUB.md`.
- `Dependencies/SideSign` is [SideSign](https://github.com/SideStore/SideSign) with HelixHub's Apple sign-in fixes
  (-20970 and -29004, December 2026) included as plain files rather than a submodule.
- `Dependencies/minimuxer` is the upstream submodule.

Helix itself is on the `helixhub` branch of this repository; the bundled IPA is built from both.
