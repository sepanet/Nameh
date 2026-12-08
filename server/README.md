# nameh-push – instant new-mail notifications for Nameh

iOS does not let an app keep a mail connection open in the background, so Nameh alone can only check
for new mail when iOS wakes it (every 15 minutes to a few hours). This small server keeps an IMAP
**IDLE** connection to each of your inboxes and, the moment a message arrives, sends a notification
through **Apple Push Notifications (APNs)**. It runs on any always-on machine: a VPS, a NAS, a Raspberry Pi.

## What you need
1. A paid Apple Developer account.
2. An APNs key: developer.apple.com › Certificates, IDs & Profiles › **Keys** › **+** › enable
   *Apple Push Notifications service (APNs)* › download `AuthKey_XXXXXXXXXX.p8` (only once). Note its **Key ID**
   and your **Team ID** (Membership page).
3. The app built **with push enabled** (see below).
4. A server reachable from the internet over **HTTPS**.

## Run it
```sh
cd server
cp ~/Downloads/AuthKey_XXXXXXXXXX.p8 AuthKey.p8
cat > .env <<EOT
APNS_KEY_ID=XXXXXXXXXX
APNS_TEAM_ID=YYYYYYYYYY
REGISTER_SECRET=$(openssl rand -hex 24)
EOT
docker compose up -d --build
cat .env    # the REGISTER_SECRET goes into the app
```
Without Docker: `go build -o nameh-push . && APNS_KEY_FILE=AuthKey.p8 APNS_KEY_ID=… APNS_TEAM_ID=… REGISTER_SECRET=… ./nameh-push`

### HTTPS with Caddy (automatic certificate)
```
push.example.com {
    reverse_proxy 127.0.0.1:8787
}
```
Check: `curl https://push.example.com/v1/health`

## Enable push in the app
- **Xcode on your Mac:** `~/Nameh-git/update.sh --enable-push`, then ▶. (This adds the Push Notifications
  entitlement; Xcode adds the capability to the App ID automatically.)
- **TestFlight workflow:** add the repository variable `ENABLE_PUSH` = `true`
  (GitHub › Settings › Secrets and variables › Actions › Variables).

Then in Nameh: **Settings › Notifications › Instant notifications** – enter the server address and the
`REGISTER_SECRET`, tap **Connect**.

## Security
- The app sends the server the IMAP user name and password of each account it should watch. They are stored
  in `data/devices.json` (mode 600). Run the server on a machine only you control, and always behind HTTPS.
- The registration secret keeps others from using your server.
- Accounts signed in with Google or Microsoft (OAuth) are not watched; connect them with an app password over
  IMAP if you want instant notifications for them. POP3 has no IDLE and is not supported.

## API
- `POST /v1/register` (Bearer secret) – `{device_token, sandbox, show_preview, sound, accounts:[{id,name,email,host,port,security,username,password}]}`
- `POST /v1/unregister` (Bearer secret) – `{device_token}`
- `GET /v1/health`
