package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"social-app/backend/internal/auth"
	database "social-app/backend/internal/db"
	"social-app/backend/internal/realtime"
	"social-app/backend/internal/social"
	"social-app/backend/migrations"
)

func TestAccountHandlersPostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	pool, err := database.Open(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	lockConn, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lockConn.Release()
	if _, err = lockConn.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lockConn.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, migrations.FS); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `TRUNCATE users, auth_rate_limits CASCADE`); err != nil {
		t.Fatal(err)
	}

	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))
	authSvc := &auth.Service{DB: pool}
	socialSvc := &social.Service{DB: pool, Log: logger}
	s := &Server{logger: logger, db: pool, auth: authSvc, social: socialSvc, events: realtime.NewHub()}

	signup, err := authSvc.Signup(ctx, "carol@example.com", "correct-horse-battery")
	if err != nil {
		t.Fatal(err)
	}
	if err = authSvc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	login, err := authSvc.Login(ctx, "carol@example.com", "correct-horse-battery", "test", "127.0.0.1")
	if err != nil {
		t.Fatal(err)
	}

	// Export returns 200 JSON without secret fields.
	expRec := httptest.NewRecorder()
	expReq := httptest.NewRequest(http.MethodGet, "/v1/me/export", nil)
	expReq.Header.Set("Authorization", "Bearer "+login.AccessToken)
	s.exportMe(expRec, expReq)
	if expRec.Code != http.StatusOK {
		t.Fatalf("export status = %d, want 200 (%s)", expRec.Code, expRec.Body.String())
	}
	expBody := expRec.Body.String()
	for _, secret := range []string{"password_hash", "token_hash", "access_token", "refresh_token"} {
		if strings.Contains(expBody, secret) {
			t.Fatalf("export leaked %q", secret)
		}
	}

	// Delete with wrong password fails 401 invalid_credentials.
	wrongRec := httptest.NewRecorder()
	wrongReq := httptest.NewRequest(http.MethodDelete, "/v1/me", bytes.NewBufferString(`{"password":"wrong-password"}`))
	wrongReq.Header.Set("Authorization", "Bearer "+login.AccessToken)
	wrongReq.Header.Set("Content-Type", "application/json")
	s.deleteMe(wrongRec, wrongReq)
	if wrongRec.Code != http.StatusUnauthorized {
		t.Fatalf("wrong password status = %d, want 401", wrongRec.Code)
	}
	var errResp apiError
	_ = json.Unmarshal(wrongRec.Body.Bytes(), &errResp)
	if errResp.Error != "invalid_credentials" {
		t.Fatalf("error = %q, want invalid_credentials", errResp.Error)
	}

	// Delete with correct password succeeds 204.
	delRec := httptest.NewRecorder()
	delReq := httptest.NewRequest(http.MethodDelete, "/v1/me", bytes.NewBufferString(`{"password":"correct-horse-battery"}`))
	delReq.Header.Set("Authorization", "Bearer "+login.AccessToken)
	delReq.Header.Set("Content-Type", "application/json")
	s.deleteMe(delRec, delReq)
	if delRec.Code != http.StatusNoContent {
		t.Fatalf("delete status = %d, want 204 (%s)", delRec.Code, delRec.Body.String())
	}

	// Second delete with the same token fails 401.
	del2Rec := httptest.NewRecorder()
	del2Req := httptest.NewRequest(http.MethodDelete, "/v1/me", bytes.NewBufferString(`{"password":"correct-horse-battery"}`))
	del2Req.Header.Set("Authorization", "Bearer "+login.AccessToken)
	del2Req.Header.Set("Content-Type", "application/json")
	s.deleteMe(del2Rec, del2Req)
	if del2Rec.Code != http.StatusUnauthorized {
		t.Fatalf("second delete status = %d, want 401", del2Rec.Code)
	}
}
