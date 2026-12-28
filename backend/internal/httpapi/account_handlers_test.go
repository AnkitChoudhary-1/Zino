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

	t.Run("outbox capability and duplicate acknowledgements", func(t *testing.T) {
		handler := s.Handler()
		request := func(method, path, body string, want int) map[string]any {
			t.Helper()
			req := httptest.NewRequest(method, path, strings.NewReader(body))
			req.Header.Set("Authorization", "Bearer "+login.AccessToken)
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()
			handler.ServeHTTP(rec, req)
			var result map[string]any
			if rec.Code != want || json.Unmarshal(rec.Body.Bytes(), &result) != nil {
				t.Fatalf("%s %s: status=%d want=%d", method, path, rec.Code, want)
			}
			return result
		}
		me := request("GET", "/v1/me", "", 200)
		if me["delivery_version"] != float64(1) || me["user_id"] != signup.UserID {
			t.Fatal("delivery capability missing from profile")
		}
		var peer string
		if err := pool.QueryRow(ctx, `INSERT INTO users(email,password_hash,email_verified_at)
			VALUES ('peer@example.test','fixture',now()) RETURNING id`).Scan(&peer); err != nil {
			t.Fatal(err)
		}
		if _, err := pool.Exec(ctx, `UPDATE profiles SET username='peer', onboarded=true WHERE user_id=$1`, peer); err != nil {
			t.Fatal(err)
		}
		conv, err := socialSvc.CreateConversation(ctx, signup.UserID, "peer")
		if err != nil {
			t.Fatal(err)
		}
		path := "/v1/conversations/" + conv.ID + "/messages/requests/"
		const body = `{"body":"queued reply"}`
		request("PUT", path+"bad", body, 409)
		path += "715bbf76-da2f-42a2-bf9a-3a30cb5ccb8f"
		created := request("PUT", path, body, 201)
		replay := request("PUT", path, body, 200)
		if replay["replayed"] != true || created["id"] == nil || replay["id"] != created["id"] {
			t.Fatal("retry did not acknowledge original message")
		}
	})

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
