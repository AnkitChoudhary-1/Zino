package realtime

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"os"
	"testing"
	"time"

	database "social-app/backend/internal/db"
)

func TestEventHubCrossInstanceFanoutPostgres(t *testing.T) {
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

	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))
	hubA := NewHub()
	hubB := NewHub()
	hubA.AttachDB(ctx, pool, logger)
	hubB.AttachDB(ctx, pool, logger)

	// Give listeners a moment to execute LISTEN.
	time.Sleep(250 * time.Millisecond)

	chA, _ := hubA.SubscribeManaged("user-a")
	chB, _ := hubB.SubscribeManaged("user-b")
	defer hubA.UnsubscribeWithStatus("user-a", chA)
	defer hubB.UnsubscribeWithStatus("user-b", chB)

	evt := Event{Type: "message", ConversationID: "conv-1", MessageID: "msg-1"}
	hubA.Publish([]string{"user-a", "user-b"}, evt)

	// hubA local subscriber must receive immediately and only once.
	select {
	case raw := <-chA:
		var got Event
		if err := json.Unmarshal(raw, &got); err != nil {
			t.Fatal(err)
		}
		if got.MessageID != "msg-1" {
			t.Fatalf("hubA got message_id=%q, want msg-1", got.MessageID)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for local event on hubA")
	}

	// hubB remote subscriber must receive via LISTEN/NOTIFY.
	select {
	case raw := <-chB:
		var got Event
		if err := json.Unmarshal(raw, &got); err != nil {
			t.Fatal(err)
		}
		if got.MessageID != "msg-1" {
			t.Fatalf("hubB got message_id=%q, want msg-1", got.MessageID)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for cross-instance event on hubB")
	}

	// Confirm hubA did not get a duplicate from its own NOTIFY.
	select {
	case dup := <-chA:
		t.Fatalf("hubA received duplicate self-origin notification: %s", string(dup))
	case <-time.After(250 * time.Millisecond):
	}
}
