package httpapi

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"social-app/backend/internal/social"
)

func (s *Server) getPost(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	post, err := s.social.Post(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, post)
}
func (s *Server) updateCaption(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "post-edit", user, 60, 15*time.Minute) {
		return
	}
	var input struct {
		Caption          *string `json:"caption"`
		CommentsDisabled *bool   `json:"comments_disabled"`
		HideLikeCount    *bool   `json:"hide_like_count"`
		SharingDisabled  *bool   `json:"sharing_disabled"`
		Visibility       *string `json:"visibility"`
		Location         *string `json:"location"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	if input.Caption == nil && input.CommentsDisabled == nil && input.HideLikeCount == nil &&
		input.SharingDisabled == nil && input.Visibility == nil && input.Location == nil {
		writeError(w, 400, "invalid_caption")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	post, err := s.social.UpdatePost(ctx, user, r.PathValue("id"), social.PostUpdate{
		Caption:          input.Caption,
		CommentsDisabled: input.CommentsDisabled,
		HideLikeCount:    input.HideLikeCount,
		SharingDisabled:  input.SharingDisabled,
		Visibility:       input.Visibility,
		Location:         input.Location,
	})
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, post)
}
func (s *Server) postLikes(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.PostLikes(ctx, user, r.PathValue("id"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, page)
}
func (s *Server) followRequests(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "requests-user", user, 600, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.FollowRequests(ctx, user, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, page)
}
func (s *Server) respondFollowRequest(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "requests-user", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.RespondFollowRequest(ctx, user, r.PathValue("id"), r.Method == "POST"); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(204)
}

// Stream the object without redirecting or disclosing a reusable storage URL.
func (s *Server) postImage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	key, err := s.social.ImageKey(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, 503, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, key)
	if err != nil {
		s.logger.Error("post image read failed")
		writeError(w, 502, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	contentType := "image/jpeg"
	switch {
	case strings.HasSuffix(key, ".png"):
		contentType = "image/png"
	case strings.HasSuffix(key, ".gif"):
		contentType = "image/gif"
	case strings.HasSuffix(key, ".mp4"):
		contentType = "video/mp4"
	case strings.HasSuffix(key, ".webm"):
		contentType = "video/webm"
	case strings.HasSuffix(key, ".mov"):
		contentType = "video/quicktime"
	}
	w.Header().Set("Content-Type", contentType)
	if _, err = io.Copy(w, body); err != nil && r.Context().Err() == nil {
		s.logger.Error("post image response interrupted")
	}
}

func (s *Server) postMediaImage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	index, err := strconv.Atoi(r.PathValue("index"))
	if err != nil || index < 0 {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	rc := http.NewResponseController(w)
	_ = rc.SetWriteDeadline(time.Now().Add(15 * time.Minute))
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	key, contentType, err := s.social.PostMediaKey(ctx, user, r.PathValue("id"), index)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, 503, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, key)
	if err != nil {
		s.logger.Error("post media read failed")
		writeError(w, 502, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if contentType == "" {
		contentType = "image/jpeg"
		if strings.HasSuffix(key, ".png") {
			contentType = "image/png"
		} else if strings.HasSuffix(key, ".gif") {
			contentType = "image/gif"
		}
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Accept-Ranges", "bytes")
	if strings.HasPrefix(contentType, "video/") && r.Header.Get("Range") != "" {
		// Support HTTP Range seeking/streaming for smooth Reels-style playback.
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
		s.logger.Error("post media response interrupted")
	}
}
