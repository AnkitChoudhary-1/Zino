package social

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"social-app/backend/internal/auth"
	database "social-app/backend/internal/db"
	"social-app/backend/migrations"
)

func TestAccountExportAndDeletePostgres(t *testing.T) {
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
	media := newMemoryMedia()
	svc := &Service{DB: pool, Media: media}

	aliceSignup, err := authSvc.Signup(ctx, "alice@example.com", "strong-password-123")
	if err != nil {
		t.Fatal(err)
	}
	if err = authSvc.VerifyEmail(ctx, aliceSignup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	aliceID := aliceSignup.UserID

	bobSignup, err := authSvc.Signup(ctx, "bob@example.com", "strong-password-456")
	if err != nil {
		t.Fatal(err)
	}
	if err = authSvc.VerifyEmail(ctx, bobSignup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	bobID := bobSignup.UserID

	// Create avatar, post, comment, DM, story, report, and session.
	png := samplePNG(t)
	if _, err = svc.SetAvatar(ctx, aliceID, png); err != nil {
		t.Fatal(err)
	}
	postCtx, err := svc.WithDelivery(ctx, aliceID, "aaf9558b-bb96-40cb-9571-aedbc9765100", "post:")
	if err != nil {
		t.Fatal(err)
	}
	post, err := svc.CreatePost(postCtx, aliceID, "hello export", png)
	if err != nil {
		t.Fatal(err)
	}
	var receipt *Delivered
	if _, err = svc.CreatePost(postCtx, aliceID, "hello export", png); !errors.As(err, &receipt) || receipt.ID != post.ID {
		t.Fatalf("replayed post: %v", err)
	}
	if _, err = svc.CreateComment(ctx, bobID, post.ID, "nice post"); err != nil {
		t.Fatal(err)
	}
	storyCtx, err := svc.WithDelivery(ctx, aliceID, "aaf9558b-bb96-40cb-9571-aedbc9765101", "story:")
	if err != nil {
		t.Fatal(err)
	}
	story, err := svc.CreateStory(storyCtx, aliceID, "my story", png)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreateStory(storyCtx, aliceID, "my story", png); !errors.As(err, &receipt) || receipt.ID != story.ID {
		t.Fatalf("replayed story: %v", err)
	}
	bob, err := svc.Me(ctx, bobID)
	if err != nil {
		t.Fatal(err)
	}
	conv, err := svc.CreateConversation(ctx, aliceID, bob.Username)
	if err != nil {
		t.Fatal(err)
	}
	mediaCtx, err := svc.WithDelivery(ctx, aliceID, "aaf9558b-bb96-40cb-9571-aedbc9765102", "media:"+conv.ID)
	if err != nil {
		t.Fatal(err)
	}
	msg, err := svc.SendMediaMessage(mediaCtx, aliceID, conv.ID, "photo", "", png)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = svc.SendMediaMessage(mediaCtx, aliceID, conv.ID, "photo", "", png); !errors.As(err, &receipt) || receipt.ID != msg.ID {
		t.Fatalf("replayed media: %v", err)
	}
	if media.count() != 4 {
		t.Fatalf("expected four unique media objects, got %d", media.count())
	}
	if err = svc.CreateReport(ctx, bobID, "post", post.ID, "spam test"); err != nil {
		t.Fatal(err)
	}
	if _, err = authSvc.Login(ctx, "alice@example.com", "strong-password-123", "test-agent", "127.0.0.1"); err != nil {
		t.Fatal(err)
	}

	// Export should include expected data and leak no secrets or raw media keys.
	exp, err := svc.ExportAccount(ctx, aliceID)
	if err != nil {
		t.Fatal(err)
	}
	if exp.Profile.Email != "alice@example.com" || len(exp.Posts) != 1 || len(exp.Stories) != 1 {
		t.Fatalf("unexpected export: %#v", exp)
	}
	if exp.Posts[0].MediaCount != 1 {
		t.Fatalf("media_count = %d, want 1", exp.Posts[0].MediaCount)
	}
	raw, err := json.Marshal(exp)
	if err != nil {
		t.Fatal(err)
	}
	rawStr := string(raw)
	for _, forbidden := range []string{"password_hash", "token_hash", "access_token", "refresh_token", "media_key", "avatar_key", "image_key"} {
		if strings.Contains(rawStr, forbidden) {
			t.Fatalf("export leaked forbidden field %q", forbidden)
		}
	}

	// Delete account and verify DB rows and media objects are gone.
	keys, err := svc.DeleteAccount(ctx, aliceID)
	if err != nil {
		t.Fatal(err)
	}
	if len(keys) == 0 {
		t.Fatal("expected collected media keys to be non-empty")
	}
	if media.count() != 0 {
		t.Fatalf("expected all media objects deleted, got %d remaining", media.count())
	}
	var userCount, sessionCount, reportCount int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM users WHERE id = $1::uuid`, aliceID).Scan(&userCount)
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM auth_sessions WHERE user_id = $1::uuid`, aliceID).Scan(&sessionCount)
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM reports WHERE target_id = $1::uuid`, post.ID).Scan(&reportCount)
	if userCount != 0 || sessionCount != 0 || reportCount != 0 {
		t.Fatalf("leftover rows after delete: users=%d sessions=%d reports=%d", userCount, sessionCount, reportCount)
	}

	// Second delete should return ErrNotFound.
	if _, err = svc.DeleteAccount(ctx, aliceID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("second delete err = %v, want ErrNotFound", err)
	}
}
