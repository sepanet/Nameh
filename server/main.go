// nameh-push: a small self-hosted relay that watches IMAP inboxes (IDLE) and sends
// instant new-mail notifications to the Nameh iOS app through Apple Push Notifications.
//
// Configuration (environment variables):
//
//	APNS_KEY_FILE     path to the AuthKey_XXXXXXXXXX.p8 from developer.apple.com › Keys
//	APNS_KEY_ID       the key's ID (10 characters)
//	APNS_TEAM_ID      your team ID (10 characters)
//	APNS_TOPIC        the app's bundle ID (default app.nameh.ios)
//	REGISTER_SECRET   a long random password; the app must send it (Settings › Notifications)
//	LISTEN            address to listen on (default :8787)
//	DATA_DIR          where registrations are stored (default ./data)
package main

import (
	"crypto/subtle"
	"encoding/json"
	"log"
	"net/http"
	"os"
	"strings"
)

func env(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func main() {
	secret := env("REGISTER_SECRET", "")
	if len(secret) < 16 {
		log.Fatal("REGISTER_SECRET must be set to at least 16 characters")
	}
	apns, err := NewAPNs(env("APNS_KEY_FILE", "AuthKey.p8"), env("APNS_KEY_ID", ""), env("APNS_TEAM_ID", ""), env("APNS_TOPIC", "app.nameh.ios"))
	if err != nil {
		log.Fatalf("APNs: %v", err)
	}
	store, err := OpenStore(env("DATA_DIR", "data"))
	if err != nil {
		log.Fatalf("store: %v", err)
	}
	hub := NewHub(store, apns)
	hub.StartAll()

	authorized := func(r *http.Request) bool {
		got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		return subtle.ConstantTimeCompare([]byte(got), []byte(secret)) == 1
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/v1/health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"ok": true, "devices": store.Count(), "watchers": hub.Count()})
	})
	mux.HandleFunc("/v1/register", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST only", http.StatusMethodNotAllowed)
			return
		}
		if !authorized(r) {
			http.Error(w, "wrong secret", http.StatusUnauthorized)
			return
		}
		var d Device
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&d); err != nil || d.Token == "" {
			http.Error(w, "bad request", http.StatusBadRequest)
			return
		}
		if err := store.Put(d); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		hub.Restart(d.Token)
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"ok": true, "accounts": len(d.Accounts)})
		log.Printf("registered device …%s with %d account(s)", tail(d.Token), len(d.Accounts))
	})
	mux.HandleFunc("/v1/unregister", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || !authorized(r) {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		var body struct {
			Token string `json:"device_token"`
		}
		json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<16)).Decode(&body)
		store.Delete(body.Token)
		hub.Stop(body.Token)
		w.Write([]byte(`{"ok":true}`))
	})

	addr := env("LISTEN", ":8787")
	log.Printf("nameh-push listening on %s", addr)
	log.Fatal(http.ListenAndServe(addr, mux))
}

func tail(s string) string {
	if len(s) > 6 {
		return s[len(s)-6:]
	}
	return s
}
