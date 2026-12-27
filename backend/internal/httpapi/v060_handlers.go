package httpapi

import (
	"net/http"
	"time"
)

func (s *Server) getNotificationPrefs(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	prefs, err := s.social.GetNotificationPrefs(ctx, user)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, prefs)
}

func (s *Server) updateNotificationPrefs(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	var input struct {
		Likes    *bool `json:"likes"`
		Comments *bool `json:"comments"`
		Follows  *bool `json:"follows"`
		DMs      *bool `json:"dms"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	prefs, err := s.social.UpdateNotificationPrefs(ctx, user, input.Likes, input.Comments, input.Follows, input.DMs)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, prefs)
}

func (s *Server) searchConversationMessages(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	items, err := s.social.SearchMessages(ctx, user, r.PathValue("id"), r.URL.Query().Get("q"), 30)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"messages": items})
}
