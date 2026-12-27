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

func TestPostCountersTriggersPostgres(t *testing.T) {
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
	svc := &Service{DB: pool, Media: newMemoryMedia()}

	a, err := authSvc.Signup(ctx, "cnt-a@example.com", "strong-password-123")
	if err != nil {
		t.Fatal(err)
	}
	_ = authSvc.VerifyEmail(ctx, a.VerificationToken)
	b, err := authSvc.Signup(ctx, "cnt-b@example.com", "strong-password-456")
	if err != nil {
		t.Fatal(err)
	}
	_ = authSvc.VerifyEmail(ctx, b.VerificationToken)

	post, err := svc.CreatePost(ctx, a.UserID, "counter test", samplePNG(t))
	if err != nil {
		t.Fatal(err)
	}

	// Insert like, comment, share.
	if err = svc.LikePost(ctx, b.UserID, post.ID); err != nil {
		t.Fatal(err)
	}
	cmt, err := svc.CreateComment(ctx, b.UserID, post.ID, "first!")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO post_shares(post_id, user_id, channel) VALUES($1::uuid, $2::uuid, 'external')`, post.ID, b.UserID); err != nil {
		t.Fatal(err)
	}

	got, err := svc.Post(ctx, a.UserID, post.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got.LikeCount != 1 || got.CommentCount != 1 || got.ShareCount != 1 {
		t.Fatalf("after inserts got likes=%d comments=%d shares=%d, want 1/1/1", got.LikeCount, got.CommentCount, got.ShareCount)
	}

	// Delete like, comment, share.
	if err = svc.UnlikePost(ctx, b.UserID, post.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.DeleteComment(ctx, b.UserID, cmt.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `DELETE FROM post_shares WHERE post_id = $1::uuid`, post.ID); err != nil {
		t.Fatal(err)
	}

	got, err = svc.Post(ctx, a.UserID, post.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got.LikeCount != 0 || got.CommentCount != 0 || got.ShareCount != 0 {
		t.Fatalf("after deletes got likes=%d comments=%d shares=%d, want 0/0/0", got.LikeCount, got.CommentCount, got.ShareCount)
	}
}
