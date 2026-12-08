package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"os"
	"sync"
	"time"
)

// APNs sends notifications with token-based (JWT, ES256) authentication over HTTP/2.
type APNs struct {
	key    *ecdsa.PrivateKey
	keyID  string
	teamID string
	topic  string
	client *http.Client
	// hostOverride replaces Apple's servers (tests only; APNS_HOST).
	hostOverride string

	mu       sync.Mutex
	jwt      string
	jwtIssue time.Time
}

// ErrGone means the device token is no longer valid (app deleted, or wrong environment).
var ErrGone = errors.New("device token no longer valid")

func NewAPNs(keyFile, keyID, teamID, topic string) (*APNs, error) {
	if keyID == "" || teamID == "" {
		return nil, errors.New("APNS_KEY_ID and APNS_TEAM_ID are required")
	}
	raw, err := os.ReadFile(keyFile)
	if err != nil {
		return nil, err
	}
	block, _ := pem.Decode(raw)
	if block == nil {
		return nil, errors.New("the .p8 file is not PEM")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("the .p8 file does not hold an EC key")
	}
	return &APNs{key: key, keyID: keyID, teamID: teamID, topic: topic,
		client: &http.Client{Timeout: 20 * time.Second}, hostOverride: os.Getenv("APNS_HOST")}, nil
}

func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// token returns a JWT, renewed every 40 minutes (Apple accepts 20–60).
func (a *APNs) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.jwt != "" && time.Since(a.jwtIssue) < 40*time.Minute {
		return a.jwt, nil
	}
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": a.keyID})
	now := time.Now()
	claims, _ := json.Marshal(map[string]any{"iss": a.teamID, "iat": now.Unix()})
	unsigned := b64(header) + "." + b64(claims)
	sum := sha256.Sum256([]byte(unsigned))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, sum[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	pad(r, sig[:32])
	pad(s, sig[32:])
	a.jwt = unsigned + "." + b64(sig)
	a.jwtIssue = now
	return a.jwt, nil
}

func pad(n *big.Int, out []byte) {
	b := n.Bytes()
	copy(out[len(out)-len(b):], b)
}

// Alert describes one notification.
type Alert struct {
	Title    string
	Subtitle string
	Body     string
	Thread   string
	Sound    bool
	Data     map[string]string
}

func (a *APNs) Send(deviceToken string, sandbox bool, alert Alert) error {
	host := "https://api.push.apple.com"
	if sandbox {
		host = "https://api.sandbox.push.apple.com"
	}
	if a.hostOverride != "" { // only for testing
		host = a.hostOverride
	}
	aps := map[string]any{
		"alert":           map[string]string{"title": alert.Title, "subtitle": alert.Subtitle, "body": alert.Body},
		"thread-id":       alert.Thread,
		"mutable-content": 1,
	}
	if alert.Sound {
		aps["sound"] = "default"
	}
	payload := map[string]any{"aps": aps}
	for k, v := range alert.Data {
		payload[k] = v
	}
	body, _ := json.Marshal(payload)
	jwt, err := a.token()
	if err != nil {
		return err
	}
	req, _ := http.NewRequest(http.MethodPost, host+"/3/device/"+deviceToken, bytes.NewReader(body))
	req.Header.Set("authorization", "bearer "+jwt)
	req.Header.Set("apns-topic", a.topic)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	resp, err := a.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		return nil
	}
	msg, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
	if resp.StatusCode == http.StatusGone || bytes.Contains(msg, []byte("BadDeviceToken")) || bytes.Contains(msg, []byte("Unregistered")) {
		return ErrGone
	}
	return fmt.Errorf("APNs %d: %s", resp.StatusCode, msg)
}
