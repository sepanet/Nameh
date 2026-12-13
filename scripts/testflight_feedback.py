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
    # Apple's service sometimes stalls on one request: try again, then go on without it.
    for attempt in range(3):
        req = urllib.request.Request(url, headers={"Authorization": "Bearer " + token()})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            print(f"HTTP {e.code} for {urllib.parse.urlsplit(url).path}: {e.read()[:300].decode(errors='replace')}", file=sys.stderr)
            if e.code < 500:
                return None
        except (TimeoutError, urllib.error.URLError, ConnectionError, OSError) as e:
            print(f"{type(e).__name__} for {urllib.parse.urlsplit(url).path} (try {attempt + 1} of 3)", file=sys.stderr)
        time.sleep(5 * (attempt + 1))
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
# The summary needs only the newest reports; the full run keeps them all.
for i, c in enumerate(crashes):
    a = c.get("attributes", {})
    info = {k: a[k] for k in SAFE if a.get(k) is not None}
    if os.environ.get("SUMMARY") == "1" and i >= 12:
        break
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

    def clean(line):
        line = re.sub(r"/Users/[^/]+/", "/Users/…/", line)
        return re.sub(r"[\w.+-]+@[\w-]+\.[\w.]+", "<e-mail>", line)

    keep = re.compile(r"^(Version:|OS Version:|Code Type:|Exception Type:|Exception Codes:|Exception Reason:|Termination Reason:|"
                      r"Triggered by Thread:|Crashed Thread:)|Fatal error|Could not open|_assertionFailure|reason:", re.I)
    # The newest first.
    for f in sorted((out / "crashes").glob("*.txt"), reverse=True)[:6]:
        text = f.read_text(encoding="utf-8")
        body = text.split("\n\n", 1)[-1]
        print("====", f.name[:19])
        js = None
        try:
            start = body.index("{", body.index("\n") if body.lstrip().startswith("{") and "\n" in body else 0)
            js = json.loads(body[start:]) if body.lstrip().startswith("{") else None
        except Exception:
            js = None
        if js is None and body.lstrip().startswith("{"):
            # .ips: a header line of JSON, then the report as JSON.
            parts = body.split("\n", 1)
            try:
                head = json.loads(parts[0])
                js = json.loads(parts[1])
                print("   ", head.get("app_version"), head.get("build_version"), head.get("os_version"))
            except Exception:
                js = None
        if js:
            print("   exception", json.dumps(js.get("exception", {}))[:300])
            print("   termination", json.dumps(js.get("termination", {}))[:400])
            for k, v in (js.get("asi") or {}).items():
                print("   asi", k, clean(json.dumps(v))[:900])
            images = js.get("usedImages", [])
            leb = js.get("lastExceptionBacktrace") or []
            threads = js.get("threads", [])
            crashed = next((t for t in threads if t.get("triggered")), None)
            for title, frames in (("last exception backtrace", leb), ("crashed thread", (crashed or {}).get("frames", []))):
                if not frames:
                    continue
                print("  ", title)
                for fr in frames[:28]:
                    img = images[fr.get("imageIndex", 0)].get("name", "?") if fr.get("imageIndex") is not None and fr.get("imageIndex") < len(images) else "?"
                    print("     ", img, clean(str(fr.get("symbol", ""))), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
            continue
        lines = body.splitlines()
        for l in lines:
            if keep.search(l):
                print("  ", clean(l.strip())[:400])
        for title in ("Application Specific Information:", "Last Exception Backtrace:"):
            if title in body:
                i = next(i for i, l in enumerate(lines) if l.startswith(title))
                print("  ", title)
                for l in lines[i + 1:i + 26]:
                    if not l.strip():
                        break
                    print("     ", clean(l.strip())[:220])
        m = re.search(r"Thread \d+ Crashed:?\n((?:.*\n){1,26})", body)
        if m:
            print("   crashed thread")
            for l in m.group(1).splitlines():
                print("     ", clean(l.strip())[:220])
# Only counts in the log: the repository (and its logs) are public.
print(f"{len(crashes)} crash report(s), {len(shots)} screenshot feedback item(s).")
