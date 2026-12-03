# Releasing Helix

1. Put the new version's notes at the **top** of `RELEASE_NOTES.md` (`## Helix X.Y`), with a line containing only
   `---` after them. Older versions' notes stay below it. Only the top section is used as the release text.
2. Bump the version: `CFBundleShortVersionString` in `LiveContainer/Info.plist` (Settings → About reads it).
3. Commit, then tag and push:

   ```sh
   git tag -a v1.2.0 -m "Helix 1.2.0"
   git push origin main v1.2.0
   ```

That's all. The tag starts the **Build and release IPA** workflow on GitHub's macOS runners: it runs the Helix Core
tests, builds the IPA, checks the entitlements are in it and that nothing personal is, and publishes the
release with the IPA attached. To redo a release, use **Actions → Build and release IPA → Run workflow** and give
the tag; the release is updated and its IPA replaced. (The release script is always taken from `main`, so this
works for older tags too.)

Publishing also turns every older release into a **draft**, so only the newest build is public (drafts are kept
and can be published again from the Releases page). The Helix Discord bot then announces the new version in
#announcements by itself within a minute or two of `source.json` updating, with the download link (and the IPA
attached when it's small enough for Discord).

After publishing, the workflow adds the new version to `source.json` (the SideStore / AltStore source) and
commits it to `main`, so anyone with the source added sees the update. The source lists only the newest version. Edit the app's description, screenshots or
news in `source.json` directly; `scripts/update_source.py` only touches the versions.

Run it from the **main** branch ("Use workflow from: Branch: main"), not from a tag: a tag carries its own, older
copy of the workflow.
