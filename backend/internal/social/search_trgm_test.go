package social

import (
	"context"
	"os"
	"testing"
	"time"

	"social-app/backend/internal/auth"
	database "social-app/backend/internal/db"
	"social-app/backend/migrations"
)

func TestEscapeLikePattern(t *testing.T) {
	cases := map[string]string{
		"alice":    "alice",
		"100%":     `100\%`,
		"a_b_c":    `a\_b\_c`,
		`foo\bar%`: `foo\\bar\%`,
	}
	for in, want := range cases {
		if got := escapeLikePattern(in); got != want {
			t.Fatalf("escapeLikePattern(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestSearchUsersLiteralWildcardsPostgres(t *testing.T) {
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

	authSvc := &auth.Service{DB: pool}
	svc := &Service{DB: pool}

	viewer, err := authSvc.Signup(ctx, "search-v@example.com", "strong-password-123")
	if err != nil {
		t.Fatal(err)
	}
	_ = authSvc.VerifyEmail(ctx, viewer.VerificationToken)
	u1, err := authSvc.Signup(ctx, "search-u1@example.com", "strong-password-123")
	if err != nil {
		t.Fatal(err)
	}
	_ = authSvc.VerifyEmail(ctx, u1.VerificationToken)
	name1 := "alpha_one"
	_, err = svc.UpdateProfile(ctx, u1.UserID, ProfileUpdate{Username: &name1})
	if err != nil {
		t.Fatal(err)
	}
	u2, err := authSvc.Signup(ctx, "search-u2@example.com", "strong-password-123")
	if err != nil {
		t.Fatal(err)
	}
	_ = authSvc.VerifyEmail(ctx, u2.VerificationToken)
	name2 := "alphaxone"
	_, err = svc.UpdateProfile(ctx, u2.UserID, ProfileUpdate{Username: &name2})
	if err != nil {
		t.Fatal(err)
	}

	// Literal underscore must match only alpha_one, not alphaxone.
	page, err := svc.SearchUsers(ctx, viewer.UserID, "alpha_", "", 20)
	if err != nil {
		t.Fatal(err)
	}
	if len(page.Users) != 1 || page.Users[0].Username != "alpha_one" {
		t.Fatalf("literal _ search returned %#v, want only alpha_one", page.Users)
	}

	// Literal % must match nothing when no username/display_name contains %.
	pctPage, err := svc.SearchUsers(ctx, viewer.UserID, "%", "", 20)
	if err != nil {
		t.Fatal(err)
	}
	if len(pctPage.Users) != 0 {
		t.Fatalf("literal %% search returned %d users, want 0", len(pctPage.Users))
	}
}
