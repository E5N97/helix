#!/usr/bin/env python3
"""Create (or update) a GitHub release for a tag and attach the IPA.

Usage: publish_release.py <tag> <ipa> <notes-file>
Env:   GITHUB_TOKEN, GITHUB_REPOSITORY (owner/name). Both are set by GitHub Actions.

The release text is the top section of the notes file, up to the first line that is
just '---', so older versions' notes can sit below it. Re-running replaces the IPA.
All other releases are then made drafts, so only the newest build is public.
"""
import json, os, sys, urllib.request, urllib.error

tag, ipa, notes_path = sys.argv[1:4]
repo = os.environ["GITHUB_REPOSITORY"]
token = os.environ["GITHUB_TOKEN"]
api = f"https://api.github.com/repos/{repo}"

def call(method, url, data=None, headers=None, raw=False):
    h = {"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
         "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "helix-release"}
    h.update(headers or {})
    body = data if raw else (json.dumps(data).encode() if data is not None else None)
    req = urllib.request.Request(url, data=body, method=method, headers=h)
    try:
        with urllib.request.urlopen(req) as r:
            txt = r.read()
            return r.status, (json.loads(txt) if txt else {})
    except urllib.error.HTTPError as e:
        return e.code, {"message": e.read().decode(errors="replace")}

lines = []
for line in open(notes_path, encoding="utf-8").read().splitlines():
    if line.strip() == "---":
        break
    lines.append(line)
body = "\n".join(lines).strip()
name = "Helix " + tag.lstrip("v")

status, rel = call("GET", f"{api}/releases/tags/{tag}")
if status == 200:
    status, rel = call("PATCH", f"{api}/releases/{rel['id']}", {"name": name, "body": body, "draft": False})
    for a in rel.get("assets", []):
        if a["name"] == os.path.basename(ipa):
            call("DELETE", f"{api}/releases/assets/{a['id']}")
else:
    status, rel = call("POST", f"{api}/releases", {"tag_name": tag, "name": name, "body": body, "draft": False, "prerelease": False})
if status not in (200, 201):
    sys.exit(f"Could not create the release: {status} {rel}")

upload = rel["upload_url"].split("{")[0] + "?name=" + os.path.basename(ipa)
with open(ipa, "rb") as f:
    status, asset = call("POST", upload, f.read(), {"Content-Type": "application/octet-stream"}, raw=True)
if status not in (200, 201):
    sys.exit(f"Could not upload the IPA: {status} {asset}")
print(f"Published {name}: {rel['html_url']}")

# Only the newest build stays public: every other published release becomes a draft (kept, and can be published
# again from the Releases page, but hidden from everyone else and its IPA no longer downloadable).
page = 1
while True:
    status, rels = call("GET", f"{api}/releases?per_page=100&page={page}")
    if status != 200 or not rels:
        break
    for r in rels:
        # Pre-releases (experimental builds, published by hand) stay up until they're removed by hand.
        if r["tag_name"] != tag and not r["draft"] and not r["prerelease"]:
            st, _ = call("PATCH", f"{api}/releases/{r['id']}", {"draft": True})
            print(f"Hid {r['tag_name']}" if st == 200 else f"Could not hide {r['tag_name']}: {st}")
    page += 1
