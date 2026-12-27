package auth

import (
	"context"
	"os"
	"testing"
	"time"

	database "social-app/backend/internal/db"
	"social-app/backend/migrations"
)

func TestAuthenticationLifecyclePostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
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
	if _, err = pool.Exec(ctx, `TRUNCATE auth_rate_limits, auth_access_tokens, auth_sessions, auth_challenges, users CASCADE`); err != nil {
		t.Fatal(err)
	}
	svc := &Service{DB: pool}
	signup, err := svc.Signup(ctx, "Person@Example.com", "correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	if signup.VerificationToken == "" {
		t.Fatal("verification token missing")
	}
	if _, err = svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1"); err == nil {
		t.Fatal("unverified account logged in")
	}
	if err = svc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	login, err := svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1")
	if err != nil {
		t.Fatal(err)
	}
	if login.AccessToken == login.RefreshToken {
		t.Fatal("access and refresh tokens are identical")
	}
	rotated, err := svc.Refresh(ctx, login.RefreshToken, "test", "127.0.0.1:1")
	if err != nil {
		t.Fatal(err)
	}
	userID, err := svc.UserForAccessToken(ctx, rotated.AccessToken)
	if err != nil {
		t.Fatal(err)
	}
	activeSessions, err := svc.Sessions(ctx, userID)
	if err != nil || len(activeSessions) != 1 {
		t.Fatalf("active sessions = %d, err = %v", len(activeSessions), err)
	}
	if err = svc.RevokeSession(ctx, userID, activeSessions[0].ID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.Refresh(ctx, login.RefreshToken, "test", "127.0.0.1:1"); err == nil {
		t.Fatal("refresh token replay accepted")
	}
	if _, err = svc.UserForAccessToken(ctx, rotated.AccessToken); err == nil {
		t.Fatal("access token survived refresh replay response")
	}
	sessions, err := svc.Sessions(ctx, userID)
	if err != nil || len(sessions) != 0 {
		t.Fatalf("sessions = %d, err = %v", len(sessions), err)
	}
	resetToken, err := svc.RequestPasswordReset(ctx, "person@example.com")
	if err != nil {
		t.Fatal(err)
	}
	if err = svc.ResetPassword(ctx, resetToken, "another correct password"); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1"); err == nil {
		t.Fatal("old password accepted")
	}
	if _, err = svc.Login(ctx, "person@example.com", "another correct password", "test", "127.0.0.1:1"); err != nil {
		t.Fatal(err)
	}
}

func TestPruneExpiredPostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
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
	if _, err = pool.Exec(ctx, `TRUNCATE auth_rate_limits, auth_access_tokens, auth_sessions, auth_challenges, users CASCADE`); err != nil {
		t.Fatal(err)
	}
	svc := &Service{DB: pool}
	signup, err := svc.Signup(ctx, "prune@example.com", "correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	stmts := []struct {
		sql  string
		args []any
	}{
		{`DELETE FROM auth_challenges WHERE user_id = $1::uuid`, []any{signup.UserID}},
		{`INSERT INTO auth_rate_limits(bucket, attempts, window_started_at) VALUES
		  ('stale', 1, now() - interval '25 hours'),
		  ('fresh', 1, now())`, nil},
		{`INSERT INTO auth_challenges(user_id, email, kind, token_hash, expires_at) VALUES
		  ($1::uuid, 'prune@example.com', 'verify_email', '\x01'::bytea, now() - interval '2 days'),
		  ($1::uuid, 'prune@example.com', 'verify_email', '\x02'::bytea, now() + interval '1 hour')`, []any{signup.UserID}},
		{`INSERT INTO auth_access_tokens(token_hash, user_id, expires_at) VALUES
		  ('\x03'::bytea, $1::uuid, now() - interval '2 days'),
		  ('\x04'::bytea, $1::uuid, now() + interval '1 minute')`, []any{signup.UserID}},
		{`INSERT INTO auth_sessions(user_id, refresh_token_hash, expires_at) VALUES
		  ($1::uuid, '\x05'::bytea, now() - interval '8 days'),
		  ($1::uuid, '\x06'::bytea, now() - interval '8 days'),
		  ($1::uuid, '\x07'::bytea, now() + interval '1 day')`, []any{signup.UserID}},
		{`UPDATE auth_sessions
		  SET replaced_by = (SELECT id FROM auth_sessions WHERE refresh_token_hash = '\x05'::bytea)
		  WHERE refresh_token_hash = '\x06'::bytea`, nil},
	}
	for _, stmt := range stmts {
		if _, err = pool.Exec(ctx, stmt.sql, stmt.args...); err != nil {
			t.Fatal(err)
		}
	}
	if err = svc.PruneExpired(ctx); err != nil {
		t.Fatal(err)
	}
	for table, want := range map[string]int{
		"auth_rate_limits":   1,
		"auth_challenges":    1,
		"auth_access_tokens": 1,
		"auth_sessions":      1,
	} {
		var got int
		if err = pool.QueryRow(ctx, `SELECT count(*) FROM `+table).Scan(&got); err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("%s rows after prune = %d, want %d", table, got, want)
		}
	}
}
