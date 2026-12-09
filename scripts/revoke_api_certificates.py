"""Revokes the Apple Development certificates that earlier CI runs created ("Created via API").

Every TestFlight run signs on a fresh machine, so Xcode creates a new development certificate each time and
Apple's limit is reached after a few runs. Certificates made on a Mac (named after the computer) and all
distribution certificates are left alone. Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 in the environment.
"""
import json, os, sys, time, urllib.request, urllib.parse, urllib.error
import jwt

API = "https://api.appstoreconnect.apple.com"
MARK = "Created via API"


def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      os.environ["ASC_KEY_P8"], algorithm="ES256",
                      headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def call(method, path, params=None):
    url = path if path.startswith("http") else API + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, method=method, headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            body = r.read()
            return json.loads(body) if body else {}
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code} for {method} {urllib.parse.urlsplit(url).path}: {e.read()[:300].decode(errors='replace')}", file=sys.stderr)
        return None


certs, page = [], call("GET", "/v1/certificates", {"limit": 200})
while page:
    certs += page.get("data", [])
    nxt = page.get("links", {}).get("next")
    page = call("GET", nxt) if nxt else None

development = {"DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT"}
targets = [c for c in certs
           if c.get("attributes", {}).get("certificateType") in development
           and MARK in (c["attributes"].get("displayName") or "") + (c["attributes"].get("name") or "")]
print(f"{len(certs)} certificates, {len(targets)} development certificates created by earlier CI runs")
revoked = 0
for c in targets:
    if call("DELETE", f"/v1/certificates/{c['id']}") is not None:
        revoked += 1
print(f"Revoked {revoked}")
