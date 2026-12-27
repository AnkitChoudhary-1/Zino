package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"social-app/backend/internal/social"
)

type stubPinger struct{ err error }

func (p stubPinger) Ping(context.Context) error { return p.err }

type stubMedia struct{}

func (stubMedia) Put(context.Context, string, string, []byte) error { return nil }
func (stubMedia) Delete(context.Context, string) error              { return nil }
func (stubMedia) URL(string) (string, error)                        { return "", nil }

func TestReadyz(t *testing.T) {
	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))

	t.Run("nil db returns 503", func(t *testing.T) {
		s := &Server{logger: logger}
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/readyz", nil)
		s.ready(rec, req)
		if rec.Code != http.StatusServiceUnavailable {
			t.Fatalf("status = %d, want %d", rec.Code, http.StatusServiceUnavailable)
		}
		var body map[string]string
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if body["status"] != "not_ready" || body["database"] != "unavailable" || body["media"] != "disabled" {
			t.Fatalf("unexpected body: %#v", body)
		}
	})

	t.Run("ping error returns 503", func(t *testing.T) {
		s := &Server{logger: logger, db: stubPinger{err: errors.New("db down")}}
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/readyz", nil)
		s.ready(rec, req)
		if rec.Code != http.StatusServiceUnavailable {
			t.Fatalf("status = %d, want %d", rec.Code, http.StatusServiceUnavailable)
		}
		var body map[string]string
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if body["status"] != "not_ready" {
			t.Fatalf("status field = %q, want not_ready", body["status"])
		}
	})

	t.Run("ok ping without media returns 200 disabled", func(t *testing.T) {
		s := &Server{logger: logger, db: stubPinger{}}
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/readyz", nil)
		s.ready(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want %d", rec.Code, http.StatusOK)
		}
		var body map[string]string
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if body["status"] != "ready" || body["database"] != "ok" || body["media"] != "disabled" {
			t.Fatalf("unexpected body: %#v", body)
		}
	})

	t.Run("ok ping with media returns 200 configured", func(t *testing.T) {
		s := &Server{logger: logger, db: stubPinger{}, social: &social.Service{Media: stubMedia{}}}
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/readyz", nil)
		s.ready(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want %d", rec.Code, http.StatusOK)
		}
		var body map[string]string
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if body["status"] != "ready" || body["database"] != "ok" || body["media"] != "configured" {
			t.Fatalf("unexpected body: %#v", body)
		}
	})
}
