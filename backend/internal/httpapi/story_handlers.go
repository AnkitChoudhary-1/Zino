package httpapi

import (
	"bytes"
	"context"
	"io"
	"mime"
	"net/http"
	"strings"
	"time"

	"social-app/backend/internal/social"
)

func (s *Server) createStory(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "story-create", user, 30, 15*time.Minute) {
		return
	}
	if r, ok = s.startDelivery(w, r, user, "story"); !ok {
		return
	}
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "multipart/form-data" {
		writeError(w, http.StatusUnsupportedMediaType, "multipart_required")
		return
	}
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Now().Add(15 * time.Minute))
	_ = rc.SetWriteDeadline(time.Now().Add(15 * time.Minute))
	r.Body = http.MaxBytesReader(w, r.Body, social.MaxVideoBytes+(1<<20))
	if err := r.ParseMultipartForm(8 << 20); err != nil {
		if strings.Contains(err.Error(), "too large") {
			writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
			return
		}
		writeError(w, http.StatusBadRequest, "invalid_multipart")
		return
	}
	defer r.MultipartForm.RemoveAll()

	file, _, err := r.FormFile("media")
	if err != nil {
		file, _, err = r.FormFile("image")
	}
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_image")
		return
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, social.MaxVideoBytes+1))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_image")
		return
	}
	if int64(len(data)) > social.MaxVideoBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
		return
	}
	caption := r.FormValue("caption")
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	item, err := s.social.CreateStory(ctx, user, caption, data)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, item)
}

func (s *Server) storyTray(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	groups, err := s.social.StoryTray(ctx, user)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"groups": groups})
}

func (s *Server) userStories(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	items, err := s.social.UserStories(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"stories": items})
}

func (s *Server) storyMedia(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	rc := http.NewResponseController(w)
	_ = rc.SetWriteDeadline(time.Now().Add(15 * time.Minute))
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	key, contentType, err := s.social.StoryMediaKey(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, http.StatusServiceUnavailable, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, key)
	if err != nil {
		s.logger.Error("story media read failed")
		writeError(w, http.StatusBadGateway, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if contentType == "" {
		contentType = "image/jpeg"
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Accept-Ranges", "bytes")
	if strings.HasPrefix(contentType, "video/") && r.Header.Get("Range") != "" {
		if rs, ok := body.(io.ReadSeeker); ok {
			http.ServeContent(w, r, "", time.Time{}, rs)
			return
		}
		if raw, err := io.ReadAll(io.LimitReader(body, social.MaxVideoBytes+1)); err == nil && int64(len(raw)) <= social.MaxVideoBytes {
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(raw))
			return
		}
	}
	if _, err = io.Copy(w, body); err != nil && r.Context().Err() == nil {
		s.logger.Error("story media response interrupted")
	}
}

func (s *Server) markStoryViewed(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.MarkStoryViewed(ctx, user, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) reactToStory(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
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
	if err := s.social.ReactToStory(ctx, user, r.PathValue("id"), strings.TrimSpace(input.Emoji)); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) removeStoryReaction(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.RemoveStoryReaction(ctx, user, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) storyViewers(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	viewers, err := s.social.StoryViewers(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"viewers": viewers})
}

func (s *Server) deleteStory(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.DeleteStory(ctx, user, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
