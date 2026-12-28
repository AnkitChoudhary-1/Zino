package social

import (
	"context"
	"os"
	"testing"
	"time"

	database "social-app/backend/internal/db"
	"social-app/backend/migrations"
)

func TestSuggestionsPostgres(t *testing.T) {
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
	lock, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Release()
	if _, err = lock.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lock.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, migrations.FS); err != nil {
		t.Fatal(err)
	}
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, query, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`TRUNCATE users CASCADE`)
	ids := map[string]string{}
	for _, name := range []string{"viewer", "peer", "mutual", "recent", "private", "blocked", "blocker", "pending", "suspended", "unfinished"} {
		var id string
		if err := pool.QueryRow(ctx, `INSERT INTO users(email,password_hash,email_verified_at) VALUES ($1,'unused',now()) RETURNING id`, name+"@example.test").Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids[name] = id
		exec(`UPDATE profiles SET username=$2, onboarded=$3, is_private=$4 WHERE user_id=$1`, id, name, name != "unfinished", name == "private")
	}
	viewer := ids["viewer"]
	exec(`UPDATE users SET status='suspended' WHERE id=$1`, ids["suspended"])
	exec(`INSERT INTO user_blocks(blocker_id,blocked_id) VALUES ($1,$2),($3,$1)`, viewer, ids["blocked"], ids["blocker"])
	exec(`INSERT INTO follow_requests(requester_id,recipient_id) VALUES ($1,$2)`, viewer, ids["pending"])
	exec(`INSERT INTO posts(user_id,image_key,visibility,published_at) VALUES
           ($1,'visible','default',now()), ($2,'hidden','only_me',now()), ($2,'future','default',now()+interval '1 day')`, ids["recent"], ids["mutual"])
	svc := &Service{DB: pool}
	page, err := svc.SuggestUsers(ctx, viewer)
	if err != nil || len(page.Users) != 3 || page.Users[0].Username != "recent" {
		t.Fatalf("initial suggestions = %+v, err = %v", page, err)
	}
	exec(`INSERT INTO follows(follower_id,following_id) VALUES ($1,$2),($2,$3)`, viewer, ids["peer"], ids["mutual"])
	page, err = svc.SuggestUsers(ctx, viewer)
	if err != nil || len(page.Users) != 2 || page.Users[0].Username != "mutual" || page.Users[0].PostCount != 0 || page.Users[1].Username != "recent" {
		t.Fatalf("personalized suggestions = %+v, err = %v", page, err)
	}
}
