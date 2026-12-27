package httpapi

import (
	"context"
	"net/http"
	"time"

	"social-app/backend/internal/realtime"
)

func (s *Server) broadcastPresence(userID string, online bool, seenAt time.Time) {
	if s.events == nil || userID == "" {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if !online && !seenAt.IsZero() {
			s.social.SetLastActive(ctx, userID, seenAt)
		}
		showSelf := s.social.ShowActiveStatus(ctx, userID)
		peers := s.social.ConversationPeerIDs(ctx, userID)
		if len(peers) == 0 {
			return
		}
		active := online && showSelf
		evt := realtime.Event{
			Type:     "presence",
			SenderID: userID,
			IsActive: &active,
		}
		if showSelf && !online && !seenAt.IsZero() {
			evt.LastActiveAt = seenAt.UTC().Format(time.RFC3339)
		}
		visiblePeers := make([]string, 0, len(peers))
		for _, peer := range peers {
			if s.social.ShowActiveStatus(ctx, peer) {
				visiblePeers = append(visiblePeers, peer)
			}
		}
		if len(visiblePeers) > 0 {
			s.events.Publish(visiblePeers, evt)
		}
	}()
}

func (s *Server) streamEvents(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	rc := http.NewResponseController(w)
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache, no-store")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	_ = rc.SetWriteDeadline(time.Time{})
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(": connected\n\n"))
	_ = rc.Flush()

	ch, becameOnline := s.events.SubscribeManaged(user)
	if becameOnline {
		s.broadcastPresence(user, true, time.Time{})
	}
	defer func() {
		becameOffline, seenAt := s.events.UnsubscribeWithStatus(user, ch)
		if becameOffline {
			s.broadcastPresence(user, false, seenAt)
		}
	}()

	keepalive := time.NewTicker(25 * time.Second)
	defer keepalive.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case msg := <-ch:
			_, _ = w.Write([]byte("data: "))
			_, _ = w.Write(msg)
			_, _ = w.Write([]byte("\n\n"))
			_ = rc.Flush()
		case <-keepalive.C:
			_, _ = w.Write([]byte(": ping\n\n"))
			_ = rc.Flush()
		}
	}
}
