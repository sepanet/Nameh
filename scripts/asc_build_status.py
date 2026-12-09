"""Prints the state of the latest TestFlight builds (processing, expiry, beta review, testers' groups).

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
    groups_of_build = [g["attributes"].get("name") for g in get(f"/v1/builds/{b['id']}/betaGroups").get("data", [])]
    print(f"build {a.get('version')} ({pre.get('platform')}, version {pre.get('version')}) uploaded {a.get('uploadedDate')}: "
          f"processing={a.get('processingState')} expired={a.get('expired')} "
          f"encryption={a.get('usesNonExemptEncryption')} minOS={a.get('minOsVersion')} "
          f"internal={detail.get('internalBuildState')} external={detail.get('externalBuildState')} "
          f"autoNotify={detail.get('autoNotifyEnabled')} groups={groups_of_build}")
groups = get("/v1/betaGroups", {"filter[app]": app}).get("data", [])
for g in groups:
    ga = g["attributes"]
    print(f"group {ga.get('name')}: internal={ga.get('isInternalGroup')} allBuilds={ga.get('hasAccessToAllBuilds')}")
