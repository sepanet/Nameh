"""Downloads TestFlight crash reports and tester feedback through the App Store Connect API.

Writes feedback/crashes/*.txt and feedback/feedback.md. Tester names and e-mail addresses are left out.
Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and BUNDLE_ID in the environment.
"""
import json, os, pathlib, sys, time, urllib.request, urllib.parse, urllib.error
import jwt

API = "https://api.appstoreconnect.apple.com"
out = pathlib.Path("feedback")
(out / "crashes").mkdir(parents=True, exist_ok=True)


def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      os.environ["ASC_KEY_P8"], algorithm="ES256",
                      headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def get(path, params=None):
    url = path if path.startswith("http") else API + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code} for {urllib.parse.urlsplit(url).path}: {e.read()[:300].decode(errors='replace')}", file=sys.stderr)
        return None


def all_pages(path, params):
    data, page = [], get(path, params)
    while page:
        data += page.get("data", [])
        nxt = page.get("links", {}).get("next")
        page = get(nxt) if nxt else None
    return data


apps = get("/v1/apps", {"filter[bundleId]": os.environ["BUNDLE_ID"]})
if not apps or not apps.get("data"):
    sys.exit("App not found for this bundle ID.")
app_id = apps["data"][0]["id"]

SAFE = ["createdDate", "comment", "deviceModel", "osVersion", "appPlatform", "devicePlatform", "deviceFamily",
        "locale", "timeZone", "architecture", "connectionType", "batteryPercentage", "appUptimeInMilliseconds",
        "diskBytesAvailable", "screenWidthInPoints", "screenHeightInPoints", "buildBundleId"]

lines = ["# TestFlight feedback\n"]
crashes = all_pages(f"/v1/apps/{app_id}/betaFeedbackCrashSubmissions", {"limit": 50, "sort": "-createdDate"})
lines.append(f"## Crashes ({len(crashes)})\n")
for c in crashes:
    a = c.get("attributes", {})
    info = {k: a[k] for k in SAFE if a.get(k) is not None}
    log = get(f"/v1/betaFeedbackCrashSubmissions/{c['id']}/crashLog")
    text = (log or {}).get("data", {}).get("attributes", {}).get("logText") or "(no crash log)"
    name = f"{a.get('createdDate', 'unknown')[:19].replace(':', '-')}_{c['id'][:8]}.txt"
    (out / "crashes" / name).write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n\n" + text, encoding="utf-8")
    lines.append(f"- **{a.get('createdDate', '')}** {a.get('deviceModel', '')} iOS {a.get('osVersion', '')} — "
                 f"{(a.get('comment') or '').strip() or '(no comment)'} → `crashes/{name}`")

shots = all_pages(f"/v1/apps/{app_id}/betaFeedbackScreenshotSubmissions", {"limit": 50, "sort": "-createdDate"})
lines.append(f"\n## Feedback with screenshots ({len(shots)})\n")
for s in shots:
    a = s.get("attributes", {})
    count = len(a.get("screenshots") or [])
    lines.append(f"- **{a.get('createdDate', '')}** {a.get('deviceModel', '')} iOS {a.get('osVersion', '')} — "
                 f"{(a.get('comment') or '').strip() or '(no comment)'} ({count} screenshot(s))")

(out / "feedback.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

# With SUMMARY=1: a short technical summary of each crash in the log (no comments, names, devices or user paths),
# for when the artifact cannot be downloaded.
if os.environ.get("SUMMARY") == "1":
    import re
    keep = re.compile(r"^(Version:|OS Version:|Exception Type:|Exception Codes:|Termination Reason:|Crashed Thread:)|Fatal error|"
                      r"Could not open|_assertionFailure|NSInvalidArgument|reason:", re.I)
    for f in sorted((out / "crashes").glob("*.txt"))[:8]:
        text = f.read_text(encoding="utf-8")
        body = text.split("\n\n", 1)[-1]
        picked = [l.strip()[:400] for l in body.splitlines() if keep.search(l)][:12]
        # The first frames of the crashed thread.
        m = re.search(r"Thread \d+ Crashed:?\n((?:.*\n){1,14})", body)
        frames = [l.strip()[:200] for l in (m.group(1).splitlines() if m else [])]
        print("----", f.name[:19])
        for l in picked + frames:
            print("  ", re.sub(r"/Users/[^/]+/", "/Users/…/", l))
# Only counts in the log: the repository (and its logs) are public.
print(f"{len(crashes)} crash report(s), {len(shots)} screenshot feedback item(s).")
