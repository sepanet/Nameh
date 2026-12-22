"""Prints the state of the latest TestFlight builds (processing, expiry, beta review, testers' groups).

With --wait BUILD it instead waits until that build number is ready for testers on every platform it was
uploaded for (iPhone and Mac), printing when each one became available.

Read-only. Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 in the environment.
"""
import json, os, sys, time, urllib.request, urllib.parse, urllib.error
import jwt

API = "https://api.appstoreconnect.apple.com"


def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      os.environ["ASC_KEY_P8"], algorithm="ES256",
                      headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def get(path, params=None):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code} for {path}: {e.read()[:300].decode(errors='replace')}")
        return {}


apps = get("/v1/apps", {"filter[bundleId]": "app.nameh.ios"}).get("data", [])
if not apps:
    sys.exit("App not found")
app = apps[0]["id"]


def wait_for(number, platforms=("IOS", "MAC_OS"), minutes=120):
    """Polls until build `number` is processed and open to internal testers on each platform."""
    start = time.time()
    done = {}
    while time.time() - start < minutes * 60:
        builds = get("/v1/builds", {"filter[app]": app, "filter[version]": number, "limit": 10,
                                    "include": "buildBetaDetail,preReleaseVersion"})
        inc = {(i["type"], i["id"]): i for i in builds.get("included", [])}
        for b in builds.get("data", []):
            rel = b.get("relationships", {})
            pre = inc.get(("preReleaseVersions", (rel.get("preReleaseVersion", {}).get("data") or {}).get("id")), {}).get("attributes", {})
            platform = pre.get("platform")
            if platform in done:
                continue
            detail = inc.get(("buildBetaDetails", (rel.get("buildBetaDetail", {}).get("data") or {}).get("id")), {}).get("attributes", {})
            if not detail:
                detail = get(f"/v1/builds/{b['id']}/buildBetaDetail").get("data", {}).get("attributes", {})
            state, internal = b["attributes"].get("processingState"), detail.get("internalBuildState")
            minutes_in = int((time.time() - start) / 60)
            if state in ("FAILED", "INVALID"):
                print(f"::error::{platform} build {number}: Apple's processing ended with {state}")
                done[platform] = state
            elif state == "VALID" and internal == "IN_BETA_TESTING":
                print(f"{platform} build {number} (version {pre.get('version')}) is available in TestFlight "
                      f"(after {minutes_in} min of waiting)")
                done[platform] = "ready"
            elif internal not in (None, "PROCESSING", "READY_FOR_BETA_TESTING"):
                print(f"{platform} build {number}: processing={state} internal={internal} (after {minutes_in} min)")
        if all(p in done for p in platforms):
            return all(done[p] == "ready" for p in platforms)
        time.sleep(60)
    missing = [p for p in platforms if p not in done]
    print(f"::warning::Not available after {minutes} min: {', '.join(missing)}")
    return False


if len(sys.argv) >= 3 and sys.argv[1] == "--wait":
    platforms = tuple(sys.argv[3:]) or ("IOS", "MAC_OS")
    if any(p not in ("IOS", "MAC_OS") for p in platforms):
        sys.exit("Unknown platform: use IOS or MAC_OS")
    sys.exit(0 if wait_for(sys.argv[2], platforms=platforms) else 1)
builds = get("/v1/builds", {"filter[app]": app, "sort": "-uploadedDate", "limit": 6,
                            "include": "buildBetaDetail,preReleaseVersion"})
inc = {(i["type"], i["id"]): i for i in builds.get("included", [])}
for b in builds.get("data", []):
    a = b["attributes"]
    rel = b.get("relationships", {})
    detail = inc.get(("buildBetaDetails", (rel.get("buildBetaDetail", {}).get("data") or {}).get("id")), {}).get("attributes", {})
    pre = inc.get(("preReleaseVersions", (rel.get("preReleaseVersion", {}).get("data") or {}).get("id")), {}).get("attributes", {})
    if not detail:  # not in the compound document: ask for it directly
        detail = get(f"/v1/builds/{b['id']}/buildBetaDetail").get("data", {}).get("attributes", {})
    print(f"build {a.get('version')} ({pre.get('platform')}, version {pre.get('version')}) uploaded {a.get('uploadedDate')}: "
          f"processing={a.get('processingState')} expired={a.get('expired')} "
          f"encryption={a.get('usesNonExemptEncryption')} minOS={a.get('minOsVersion')} "
          f"internal={detail.get('internalBuildState')} external={detail.get('externalBuildState')} "
          f"autoNotify={detail.get('autoNotifyEnabled')}")
groups = get("/v1/betaGroups", {"filter[app]": app}).get("data", [])
for g in groups:
    ga = g["attributes"]
    print(f"group {ga.get('name')}: internal={ga.get('isInternalGroup')} allBuilds={ga.get('hasAccessToAllBuilds')}")
