#!/usr/bin/env python3
"""Adds a release to source.json, Helix's SideStore / AltStore source.

    python3 scripts/update_source.py v2.0.12 Helix.ipa RELEASE_NOTES.md source.json [Payload]

Run by the release workflow after each release is published. The newest version goes first; running it
again for the same version replaces that entry. With a Payload folder, the build number and minimum
iOS version are read from the app's Info.plist.
"""
import datetime, hashlib, json, os, plistlib, re, sys

REPO = "E5N97/helix"

def notes_for(version, path):
    """The release's section of RELEASE_NOTES.md as plain text (SideStore shows it unformatted)."""
    text = open(path, encoding="utf-8").read()
    short = ".".join(version.split(".")[:2])
    for head in (version, short):
        m = re.search(rf"^## Helix {re.escape(head)}\s*\n(.*?)(?=^## |\Z)", text, re.S | re.M)
        if m:
            break
    else:
        return f"Helix {version}."
    section = re.split(r"^---\s*$", m.group(1), maxsplit=1, flags=re.M)[0]  # the "---" divider ends it
    lines, out = section.strip().splitlines(), []
    for line in lines:
        s = line.strip()
        if out and s and not s.startswith(("-", "#")) and out[-1] and not out[-1].endswith(":"):
            out[-1] += " " + s            # re-join hard-wrapped lines
            continue
        s = re.sub(r"^#+\s*", "", s)
        s = re.sub(r"^- ", "• ", s)
        out.append(s)
    plain = "\n".join(out)
    plain = re.sub(r"\*\*(.+?)\*\*", r"\1", plain)
    plain = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", plain)
    plain = re.sub(r"`([^`]+)`", r"\1", plain)
    return re.sub(r"\n{3,}", "\n\n", plain).strip()

def main():
    tag, ipa, notes, source = sys.argv[1:5]
    payload = sys.argv[5] if len(sys.argv) > 5 else None
    version = tag.lstrip("v")
    entry = {
        "version": version,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes_for(version, notes),
        "downloadURL": f"https://github.com/{REPO}/releases/download/{tag}/Helix.ipa",
        "size": os.path.getsize(ipa),
        "md5": hashlib.md5(open(ipa, "rb").read()).hexdigest(),
        "sha256": hashlib.sha256(open(ipa, "rb").read()).hexdigest(),
        "minOSVersion": "27.0",
    }
    if payload:
        app = next(os.path.join(payload, d) for d in os.listdir(payload) if d.endswith(".app"))
        info = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
        if info.get("CFBundleShortVersionString") != version:
            sys.exit(f"The IPA says {info.get('CFBundleShortVersionString')}, the tag says {version}")
        entry["buildVersion"] = str(info["CFBundleVersion"])
        entry["minOSVersion"] = info.get("MinimumOSVersion", "27.0")

    data = json.load(open(source, encoding="utf-8"))
    app = data["apps"][0]
    # Only the newest build is published (older releases are drafts), so the source lists just that one.
    app["versions"] = [entry]
    # Keep the top-level fields older SideStore / AltStore versions read in step with the newest version.
    for k in ("version", "localizedDescription", "downloadURL", "size", "date"):
        app[{"localizedDescription": "versionDescription", "date": "versionDate"}.get(k, k)] = entry[k]
    with open(source, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"source.json: Helix {version} ({entry['size']} bytes)")

if __name__ == "__main__":
    main()
