package realtime

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const realtimeChannel = "realtime_events"

// Event is the payload delivered to connected clients over SSE.
type Event struct {
	Type           string `json:"type"`
	ConversationID string `json:"conversation_id,omitempty"`
	MessageID      string `json:"message_id,omitempty"`
	SenderID       string `json:"sender_id,omitempty"`
	IsActive       *bool  `json:"is_active,omitempty"`
	LastActiveAt   string `json:"last_active_at,omitempty"`
}

type envelope struct {
	Origin  string   `json:"origin"`
	UserIDs []string `json:"user_ids"`
	Event   Event    `json:"event"`
}

// Hub tracks local SSE subscribers and fans events out across API instances
// through PostgreSQL LISTEN/NOTIFY.
type Hub struct {
	origin   string
	mu       sync.RWMutex
	clients  map[string]map[chan []byte]struct{}
	lastSeen map[string]time.Time
	notifyDB *pgxpool.Pool
	logger   *slog.Logger
}

func newOriginID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return time.Now().UTC().Format(time.RFC3339Nano)
	}
	return hex.EncodeToString(b[:])
}

func NewHub() *Hub {
	return &Hub{
		origin:   newOriginID(),
		clients:  make(map[string]map[chan []byte]struct{}),
		lastSeen: make(map[string]time.Time),
	}
}

// AttachDB enables cross-instance fan-out via PostgreSQL LISTEN/NOTIFY.
func (h *Hub) AttachDB(ctx context.Context, pool *pgxpool.Pool, logger *slog.Logger) {
	if h == nil || pool == nil {
		return
	}
	h.mu.Lock()
	h.notifyDB = pool
	h.logger = logger
	h.mu.Unlock()
	go h.listenLoop(ctx, pool.Config().ConnString())
}

func (h *Hub) listenLoop(ctx context.Context, connString string) {
	backoff := 500 * time.Millisecond
	const maxBackoff = 15 * time.Second
	for {
		if ctx.Err() != nil {
			return
		}
		err := h.listenOnce(ctx, connString)
		if ctx.Err() != nil {
			return
		}
		if err != nil && h.logger != nil {
			h.logger.Warn("realtime listener disconnected; retrying", "backoff_ms", backoff.Milliseconds())
		}
		timer := time.NewTimer(backoff)
		select {
		case <-ctx.Done():
			timer.Stop()
			return
		case <-timer.C:
		}
		backoff *= 2
		if backoff > maxBackoff {
			backoff = maxBackoff
		}
	}
}

func (h *Hub) listenOnce(ctx context.Context, connString string) error {
	connCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	conn, err := pgx.Connect(connCtx, connString)
	cancel()
	if err != nil {
		return err
	}
	defer func() {
		closeCtx, closeCancel := context.WithTimeout(context.Background(), 2*time.Second)
		_ = conn.Close(closeCtx)
		closeCancel()
	}()
	if _, err = conn.Exec(ctx, "LISTEN "+realtimeChannel); err != nil {
		return err
	}
	for {
		notification, err := conn.WaitForNotification(ctx)
		if err != nil {
			return err
		}
		h.handleNotification(notification.Payload)
	}
}

func (h *Hub) handleNotification(raw string) {
	var env envelope
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		return
	}
	// Skip notifications originating from this process (already delivered locally).
	if env.Origin == "" || env.Origin == h.origin || len(env.UserIDs) == 0 {
		return
	}
	h.deliverLocal(env.UserIDs, env.Event)
}

func (h *Hub) UnsubscribeWithStatus(userID string, ch chan []byte) (bool, time.Time) {
	var becameOffline bool
	var seenAt time.Time
	h.mu.Lock()
	if subs, ok := h.clients[userID]; ok {
		delete(subs, ch)
		if len(subs) == 0 {
			delete(h.clients, userID)
			becameOffline = true
			seenAt = time.Now().UTC()
			h.lastSeen[userID] = seenAt
		}
	}
	h.mu.Unlock()
	close(ch)
	return becameOffline, seenAt
}

func (h *Hub) SubscribeManaged(userID string) (chan []byte, bool) {
	ch := make(chan []byte, 32)
	h.mu.Lock()
	becameOnline := len(h.clients[userID]) == 0
	if h.clients[userID] == nil {
		h.clients[userID] = make(map[chan []byte]struct{})
	}
	h.clients[userID][ch] = struct{}{}
	h.mu.Unlock()
	return ch, becameOnline
}

func (h *Hub) IsOnline(userID string) bool {
	if h == nil || userID == "" {
		return false
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.clients[userID]) > 0
}

func (h *Hub) LastActive(userID string) *time.Time {
	if h == nil || userID == "" {
		return nil
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	if t, ok := h.lastSeen[userID]; ok {
		cp := t
		return &cp
	}
	return nil
}

func (h *Hub) deliverLocal(userIDs []string, evt Event) {
	payload, err := json.Marshal(evt)
	if err != nil {
		return
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, uid := range userIDs {
		for ch := range h.clients[uid] {
			select {
			case ch <- payload:
			default:
			}
		}
	}
}

func (h *Hub) Publish(userIDs []string, evt Event) {
	if h == nil || len(userIDs) == 0 {
		return
	}
	// Fast path: deliver immediately to local subscribers.
	h.deliverLocal(userIDs, evt)

	h.mu.RLock()
	pool := h.notifyDB
	logger := h.logger
	origin := h.origin
	h.mu.RUnlock()
	if pool == nil {
		return
	}
	envBytes, err := json.Marshal(envelope{
		Origin:  origin,
		UserIDs: userIDs,
		Event:   evt,
	})
	if err != nil {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if _, err := pool.Exec(ctx, `SELECT pg_notify($1, $2)`, realtimeChannel, string(envBytes)); err != nil && logger != nil {
			logger.Warn("realtime notify failed")
		}
	}()
}
