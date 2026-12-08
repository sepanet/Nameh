package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
)

// Account is one IMAP inbox to watch.
type Account struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Email    string `json:"email"`
	Host     string `json:"host"`
	Port     int    `json:"port"`
	Security string `json:"security"` // ssl, startTLS, none
	Username string `json:"username"`
	Password string `json:"password"`
}

// Device is one installation of the app.
type Device struct {
	Token       string    `json:"device_token"`
	Sandbox     bool      `json:"sandbox"`
	ShowPreview bool      `json:"show_preview"`
	Sound       bool      `json:"sound"`
	Accounts    []Account `json:"accounts"`
}

// Store keeps registrations in one JSON file (readable only by the server's user).
type Store struct {
	mu      sync.Mutex
	path    string
	devices map[string]Device
}

func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{path: filepath.Join(dir, "devices.json"), devices: map[string]Device{}}
	if data, err := os.ReadFile(s.path); err == nil {
		_ = json.Unmarshal(data, &s.devices)
	}
	return s, nil
}

func (s *Store) save() error {
	data, err := json.MarshalIndent(s.devices, "", " ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

func (s *Store) Put(d Device) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.devices[d.Token] = d
	return s.save()
}

func (s *Store) Delete(token string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.devices, token)
	_ = s.save()
}

func (s *Store) Get(token string) (Device, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d, ok := s.devices[token]
	return d, ok
}

func (s *Store) All() []Device {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]Device, 0, len(s.devices))
	for _, d := range s.devices {
		out = append(out, d)
	}
	return out
}

func (s *Store) Count() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.devices)
}
