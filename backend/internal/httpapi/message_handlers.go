package httpapi

import (
	"context"
	"io"
	"net/http"
	"strings"
	"time"

	"social-app/backend/internal/push"
	"social-app/backend/internal/realtime"
	"social-app/backend/internal/social"
)

func (s *Server) attachPresence(ctx context.Context, viewerID string, c *social.Conversation) {
	if s.events == nil || c == nil {
		return
	}
	if !s.social.ShowActiveStatus(ctx, viewerID) || !s.social.ShowActiveStatus(ctx, c.User.UserID) {
		c.IsActive = false
		c.LastActiveAt = nil
		return
	}
	c.IsActive = s.events.IsOnline(c.User.UserID)
	if !c.IsActive {
		if seen := s.events.LastActive(c.User.UserID); seen != nil {
			c.LastActiveAt = seen
		} else {
			c.LastActiveAt = s.social.LastActiveAt(ctx, c.User.UserID)
		}
	}
}

func (s *Server) notifyPeerMessage(ctx context.Context, conversationID, messageID, senderID, action, preview string) {
	low, high, err := s.social.ConversationParticipants(ctx, conversationID)
	if err != nil {
		return
	}
	peer := high
	if senderID == high {
		peer = low
	}
	if !s.social.AllowsNotification(ctx, peer, "dm") {
		return
	}
	title := "New message"
	if username := s.social.UsernameByID(ctx, senderID); username != "" {
		title = "@" + username
	}
	s.sendPushMessageAsync(peer, push.Message{
		DataOnly: true,
		Data: map[string]string{
			"type":            "message",
			"action":          action,
			"conversation_id": conversationID,
			"message_id":      messageID,
			"title":           title,
			"body":            preview,
		},
	})
}

func (s *Server) broadcastConversation(ctx context.Context, conversationID, eventType, messageID, senderID string) {
	if s.events == nil {
		return
	}
	low, high, err := s.social.ConversationParticipants(ctx, conversationID)
	if err != nil {
		return
	}
	s.events.Publish([]string{low, high}, realtime.Event{
		Type:           eventType,
		ConversationID: conversationID,
		MessageID:      messageID,
		SenderID:       senderID,
	})
}

func (s *Server) conversations(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.Conversations(ctx, user, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	for i := range page.Conversations {
		s.attachPresence(ctx, user, &page.Conversations[i])
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) unreadMessages(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	count, err := s.social.UnreadMessageCount(ctx, user)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"count": count})
}

func (s *Server) createConversation(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "conversation-start", user, 120, 15*time.Minute) {
		return
	}
	var input struct {
		Username string `json:"username"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	conversation, err := s.social.CreateConversation(ctx, user, input.Username)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.attachPresence(ctx, user, &conversation)
	writeJSON(w, http.StatusOK, conversation)
}

func (s *Server) conversation(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	conversation, err := s.social.Conversation(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.attachPresence(ctx, user, &conversation)
	writeJSON(w, http.StatusOK, conversation)
}

func (s *Server) messages(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.Messages(ctx, user, r.PathValue("id"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) sendMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	if r, ok = s.startDelivery(w, r, user, "text"); !ok {
		return
	}
	var input struct {
		Body      string `json:"body"`
		ReplyToID string `json:"reply_to_id"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.SendMessage(ctx, user, r.PathValue("id"), input.Body, input.ReplyToID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.new", message.ID, user)
	s.notifyPeerMessage(ctx, message.ConversationID, message.ID, user, "new", message.Body)
	writeJSON(w, http.StatusCreated, message)
}

func (s *Server) sendMediaMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 120, 15*time.Minute) {
		return
	}
	if r, ok = s.startDelivery(w, r, user, "media"); !ok {
		return
	}
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Now().Add(15 * time.Minute))
	_ = rc.SetWriteDeadline(time.Now().Add(15 * time.Minute))
	r.Body = http.MaxBytesReader(w, r.Body, int64(social.MaxVideoBytes)+(2<<20))
	if err := r.ParseMultipartForm(4 << 20); err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_media"})
		return
	}
	defer r.MultipartForm.RemoveAll()
	file, fh, err := r.FormFile("media")
	if err != nil {
		file, fh, err = r.FormFile("image")
	}
	if err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_media"})
		return
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, social.MaxVideoBytes+1))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_media"})
		return
	}
	kind := strings.ToLower(strings.TrimSpace(r.FormValue("kind")))
	if kind == "" && fh != nil {
		lower := strings.ToLower(fh.Filename)
		if strings.HasSuffix(lower, ".m4a") || strings.HasSuffix(lower, ".aac") || strings.HasSuffix(lower, ".mp3") || strings.HasSuffix(lower, ".ogg") || strings.HasSuffix(lower, ".wav") {
			kind = "audio"
		}
	}
	caption := r.FormValue("caption")
	replyToID := r.FormValue("reply_to_id")
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	message, err := s.social.SendMediaMessage(ctx, user, r.PathValue("id"), caption, replyToID, data, kind)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.new", message.ID, user)
	preview := "Sent a photo"
	switch message.MessageType {
	case "audio":
		preview = "Sent a voice message"
	case "video":
		preview = "Sent a video"
		if message.Body != "" {
			preview = "Video: " + message.Body
		}
	default:
		if message.Body != "" {
			preview = "Photo: " + message.Body
		}
	}
	s.notifyPeerMessage(ctx, message.ConversationID, message.ID, user, "new", preview)
	writeJSON(w, http.StatusCreated, message)
}

func (s *Server) messageMedia(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	data, contentType, err := s.social.MessageMedia(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func (s *Server) editMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	var input struct {
		Body string `json:"body"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.EditMessage(ctx, user, r.PathValue("id"), input.Body)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.updated", message.ID, user)
	preview := message.Body
	if message.MessageType == "image" || message.MediaURL != "" {
		if preview != "" {
			preview = "Photo: " + preview
		} else {
			preview = "Sent a photo"
		}
	}
	s.notifyPeerMessage(ctx, message.ConversationID, message.ID, user, "edit", preview)
	writeJSON(w, http.StatusOK, message)
}

func (s *Server) unsendMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.UnsendMessage(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.updated", message.ID, user)
	s.notifyPeerMessage(ctx, message.ConversationID, message.ID, user, "delete", "")
	writeJSON(w, http.StatusOK, message)
}

func (s *Server) forwardMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	var input struct {
		ConversationID string `json:"conversation_id"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.ForwardMessage(ctx, user, r.PathValue("id"), input.ConversationID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.new", message.ID, user)
	preview := message.Body
	switch message.MessageType {
	case "video":
		if preview == "" {
			preview = "Forwarded a video"
		}
	case "image":
		if preview == "" {
			preview = "Forwarded a photo"
		}
	case "post_share":
		if preview == "" {
			preview = "Forwarded a post"
		}
	}
	s.notifyPeerMessage(ctx, message.ConversationID, message.ID, user, "new", preview)
	writeJSON(w, http.StatusCreated, message)
}

func (s *Server) setMessageReaction(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 600, 15*time.Minute) {
		return
	}
	var input struct {
		Emoji string `json:"emoji"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.SetMessageReaction(ctx, user, r.PathValue("id"), input.Emoji)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.reaction", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *Server) removeMessageReaction(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.RemoveMessageReaction(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.reaction", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *Server) typingIndicator(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-typing", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	convID := r.PathValue("id")
	low, high, err := s.social.ConversationParticipants(ctx, convID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	if user != low && user != high {
		writeJSON(w, http.StatusNotFound, apiError{Error: "not_found"})
		return
	}
	peer := high
	if user == high {
		peer = low
	}
	s.events.Publish([]string{peer}, realtime.Event{
		Type:           "typing",
		ConversationID: convID,
		SenderID:       user,
	})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) markConversationRead(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-read", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	convID := r.PathValue("id")
	if err := s.social.MarkConversationRead(ctx, user, convID); err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, convID, "message.read", "", user)
	w.WriteHeader(http.StatusNoContent)
}
