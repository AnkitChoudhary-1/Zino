package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"social-app/backend/internal/social"
)

func (s *Server) requireSocialUser(w http.ResponseWriter, r *http.Request) (string, bool) {
	if s.auth == nil || s.social == nil {
		writeError(w, http.StatusServiceUnavailable, "social_not_configured")
		return "", false
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return "", false
	}
	return userID, true
}

func (s *Server) allowBucket(w http.ResponseWriter, r *http.Request, kind, value string, maximum int, window time.Duration) bool {
	ctx, cancel := contextTimeout(r)
	defer cancel()
	allowed, err := s.auth.Allow(ctx, rateBucket(kind, value), maximum, window)
	if err != nil || !allowed {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return false
	}
	return true
}

func (s *Server) startDelivery(w http.ResponseWriter, r *http.Request, user, kind string) (*http.Request, bool) {
	if r.Method != http.MethodPut {
		return r, true
	}
	ctx, err := s.social.WithDelivery(r.Context(), user, r.PathValue("requestID"), kind+":"+r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return r, false
	}
	return r.WithContext(ctx), true
}

func (s *Server) writeSocialError(w http.ResponseWriter, err error) {
	var delivered *social.Delivered
	switch {
	case errors.As(err, &delivered):
		writeJSON(w, http.StatusOK, map[string]any{"id": delivered.ID, "replayed": true})
	case errors.Is(err, social.ErrDeliveryConflict):
		writeError(w, http.StatusConflict, "invalid_delivery_id")
	case errors.Is(err, social.ErrNotFound):
		writeError(w, http.StatusNotFound, "not_found")
	case errors.Is(err, social.ErrUsernameTaken):
		writeError(w, http.StatusConflict, "username_taken")
	case errors.Is(err, social.ErrCannotFollowSelf):
		writeError(w, http.StatusBadRequest, "cannot_follow_self")
	case errors.Is(err, social.ErrCannotBlockSelf):
		writeError(w, http.StatusBadRequest, "cannot_block_self")
	case errors.Is(err, social.ErrCannotMessageSelf):
		writeError(w, http.StatusBadRequest, "cannot_message_self")
	case errors.Is(err, social.ErrInvalidReport):
		writeError(w, http.StatusBadRequest, "invalid_report")
	case errors.Is(err, social.ErrInvalidShareChannel):
		writeError(w, http.StatusBadRequest, "invalid_share_channel")
	case errors.Is(err, social.ErrMediaNotConfigured):
		writeError(w, http.StatusServiceUnavailable, "media_not_configured")
	case errors.Is(err, social.ErrInvalidCursor):
		writeError(w, http.StatusBadRequest, "invalid_cursor")
	case errors.Is(err, social.ErrInvalidLimit):
		writeError(w, http.StatusBadRequest, "invalid_limit")
	case errors.Is(err, social.ErrInvalidUsername):
		writeError(w, http.StatusBadRequest, "invalid_username")
	case errors.Is(err, social.ErrInvalidDisplayName):
		writeError(w, http.StatusBadRequest, "invalid_display_name")
	case errors.Is(err, social.ErrInvalidBio):
		writeError(w, http.StatusBadRequest, "invalid_bio")
	case errors.Is(err, social.ErrInvalidCaption):
		writeError(w, http.StatusBadRequest, "invalid_caption")
	case errors.Is(err, social.ErrInvalidComment):
		writeError(w, http.StatusBadRequest, "invalid_comment")
	case errors.Is(err, social.ErrInvalidMessage):
		writeError(w, http.StatusBadRequest, "invalid_message")
	case errors.Is(err, social.ErrInvalidQuery):
		writeError(w, http.StatusBadRequest, "invalid_query")
	case errors.Is(err, social.ErrInvalidImage):
		writeError(w, http.StatusBadRequest, "invalid_image")
	case errors.Is(err, social.ErrImageTooLarge):
		writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
	default:
		s.logger.Error("social request failed")
		writeError(w, http.StatusInternalServerError, "server_error")
	}
}

func parsePageQuery(r *http.Request) (int, string, error) {
	values, err := url.ParseQuery(r.URL.RawQuery)
	if err != nil {
		// Query() silently drops malformed escapes, which would turn a
		// corrupt cursor into a first-page response. Reject it explicitly.
		return 0, "", social.ErrInvalidCursor
	}
	limit := social.DefaultPageSize
	if raw := values.Get("limit"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > social.MaxPageSize {
			return 0, "", social.ErrInvalidLimit
		}
		limit = parsed
	}
	return limit, values.Get("cursor"), nil
}

func (s *Server) me(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	profile, err := s.social.Me(ctx, userID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, struct {
		social.Profile
		DeliveryVersion int `json:"delivery_version"`
	}{profile, 1})
}

func (s *Server) updateMe(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "profile-user", userID, 60, 15*time.Minute) {
		return
	}
	var input struct {
		Username         *string `json:"username"`
		DisplayName      *string `json:"display_name"`
		Bio              *string `json:"bio"`
		IsPrivate        *bool   `json:"is_private"`
		ShowActiveStatus *bool   `json:"show_active_status"`
		BirthDate        *string `json:"birth_date"`
		Onboarded        *bool   `json:"onboarded"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	profile, err := s.social.UpdateProfile(ctx, userID, social.ProfileUpdate{
		Username:         input.Username,
		DisplayName:      input.DisplayName,
		Bio:              input.Bio,
		IsPrivate:        input.IsPrivate,
		ShowActiveStatus: input.ShowActiveStatus,
		BirthDate:        input.BirthDate,
		Onboarded:        input.Onboarded,
	})
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	if input.ShowActiveStatus != nil {
		if *input.ShowActiveStatus {
			s.broadcastPresence(userID, s.events.IsOnline(userID), time.Time{})
		} else {
			s.broadcastPresence(userID, false, time.Time{})
		}
	}
	writeJSON(w, http.StatusOK, profile)
}

func (s *Server) profile(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	profile, err := s.social.Profile(ctx, userID, r.PathValue("username"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, profile)
}

func (s *Server) follow(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "follow-user", userID, 120, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.Follow(ctx, userID, r.PathValue("username")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	if targetID := s.social.UserIDByUsername(ctx, r.PathValue("username")); targetID != "" {
		s.notifySocialEvent(ctx, targetID, userID, "follow", "", "started following you")
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) unfollow(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "follow-user", userID, 120, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.Unfollow(ctx, userID, r.PathValue("username")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) feed(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.Feed(ctx, userID, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) explore(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	var page social.PostPage
	if tag := strings.TrimSpace(r.URL.Query().Get("tag")); tag != "" {
		page, err = s.social.ExploreByTag(ctx, userID, tag, cursor, limit)
	} else {
		page, err = s.social.Explore(ctx, userID, cursor, limit)
	}
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) userPosts(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.UserPosts(ctx, userID, r.PathValue("username"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) createPost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if s.social.Media == nil {
		writeError(w, http.StatusServiceUnavailable, "media_not_configured")
		return
	}
	if !s.allowBucket(w, r, "post-user", userID, 30, 15*time.Minute) {
		return
	}
	if r, ok = s.startDelivery(w, r, userID, "post"); !ok {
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
	r.Body = http.MaxBytesReader(w, r.Body, int64(social.MaxVideoBytes)+(2<<20))
	if err := r.ParseMultipartForm(4 << 20); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
		} else {
			writeError(w, http.StatusBadRequest, "invalid_request")
		}
		return
	}
	if r.MultipartForm != nil {
		defer r.MultipartForm.RemoveAll()
	}
	headers := r.MultipartForm.File["images"]
	if len(headers) == 0 {
		headers = r.MultipartForm.File["media"]
	}
	if len(headers) == 0 {
		headers = r.MultipartForm.File["image"]
	}
	if len(headers) == 0 {
		writeError(w, http.StatusBadRequest, "image_required")
		return
	}
	if len(headers) > social.MaxPostImages {
		writeError(w, http.StatusBadRequest, "invalid_image")
		return
	}
	images := make([][]byte, 0, len(headers))
	for _, fh := range headers {
		file, err := fh.Open()
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request")
			return
		}
		data, err := io.ReadAll(io.LimitReader(file, social.MaxVideoBytes+1))
		_ = file.Close()
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request")
			return
		}
		if len(data) > social.MaxVideoBytes {
			writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
			return
		}
		images = append(images, data)
	}
	var publishedAt *time.Time
	if rawPub := strings.TrimSpace(r.FormValue("published_at")); rawPub != "" {
		if t, perr := time.Parse(time.RFC3339, rawPub); perr == nil {
			publishedAt = &t
		}
	}
	var altTexts []string
	if rawAlts := strings.TrimSpace(r.FormValue("alt_texts")); rawAlts != "" {
		_ = json.Unmarshal([]byte(rawAlts), &altTexts)
	}
	controls := social.PostControls{
		CommentsDisabled: r.FormValue("comments_disabled") == "true" || r.FormValue("comments_disabled") == "1",
		HideLikeCount:    r.FormValue("hide_like_count") == "true" || r.FormValue("hide_like_count") == "1",
		SharingDisabled:  r.FormValue("sharing_disabled") == "true" || r.FormValue("sharing_disabled") == "1",
		Visibility:       strings.TrimSpace(r.FormValue("visibility")),
		Location:         strings.TrimSpace(r.FormValue("location")),
		AspectMode:       strings.TrimSpace(r.FormValue("aspect_mode")),
		PublishedAt:      publishedAt,
		AltTexts:         altTexts,
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	post, err := s.social.CreatePostWithImages(ctx, userID, r.FormValue("caption"), images, controls)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, post)
}

func (s *Server) deletePost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.DeletePost(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) likePost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "like-user", userID, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.LikePost(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	if ownerID := s.social.PostOwnerID(ctx, r.PathValue("id")); ownerID != "" {
		s.notifySocialEvent(ctx, ownerID, userID, "like", r.PathValue("id"), "liked your post")
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) unlikePost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "like-user", userID, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.UnlikePost(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) listComments(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.Comments(ctx, userID, r.PathValue("id"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) createComment(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "comment-user", userID, 120, 15*time.Minute) {
		return
	}
	var input struct {
		Body     string `json:"body"`
		ParentID string `json:"parent_id"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	comment, err := s.social.CreateCommentReply(ctx, userID, r.PathValue("id"), input.Body, input.ParentID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	if ownerID := s.social.PostOwnerID(ctx, r.PathValue("id")); ownerID != "" {
		s.notifySocialEvent(ctx, ownerID, userID, "comment", r.PathValue("id"), "commented: "+comment.Body)
	}
	writeJSON(w, http.StatusCreated, comment)
}

func (s *Server) deleteComment(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.DeleteComment(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func decodeOptionalJSONBody(w http.ResponseWriter, r *http.Request, target any) bool {
	if r.Body == nil {
		return true
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16<<10))
	if err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeError(w, http.StatusRequestEntityTooLarge, "request_too_large")
		} else {
			writeError(w, http.StatusBadRequest, "invalid_request")
		}
		return false
	}
	if len(bytes.TrimSpace(body)) == 0 {
		return true
	}
	if !strings.HasPrefix(strings.ToLower(r.Header.Get("Content-Type")), "application/json") {
		writeError(w, http.StatusUnsupportedMediaType, "json_required")
		return false
	}
	if err := json.Unmarshal(body, target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return false
	}
	return true
}

func (s *Server) suggestUsers(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok || !s.allowBucket(w, r, "suggest-user", userID, 60, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.SuggestUsers(ctx, userID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) searchUsers(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "search-user", userID, 600, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.SearchUsers(ctx, userID, r.URL.Query().Get("q"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) notifications(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "notify-user", userID, 600, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.Notifications(ctx, userID, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) unreadNotificationCount(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "notify-user", userID, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	count, err := s.social.UnreadNotificationCount(ctx, userID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"count": count})
}

func (s *Server) markNotificationsRead(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "notify-user", userID, 600, 15*time.Minute) {
		return
	}
	var input struct {
		ID string `json:"id"`
	}
	if !decodeOptionalJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.MarkNotificationsRead(ctx, userID, input.ID); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) uploadAvatar(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if s.social.Media == nil {
		writeError(w, http.StatusServiceUnavailable, "media_not_configured")
		return
	}
	if !s.allowBucket(w, r, "profile-user", userID, 30, 15*time.Minute) {
		return
	}
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "multipart/form-data" {
		writeError(w, http.StatusUnsupportedMediaType, "multipart_required")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, int64(social.MaxImageBytes)+(128<<10))
	if err := r.ParseMultipartForm(1 << 20); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
		} else {
			writeError(w, http.StatusBadRequest, "invalid_request")
		}
		return
	}
	if r.MultipartForm != nil {
		defer r.MultipartForm.RemoveAll()
	}
	file, _, err := r.FormFile("image")
	if err != nil {
		writeError(w, http.StatusBadRequest, "image_required")
		return
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, social.MaxImageBytes+1))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return
	}
	if len(data) > social.MaxImageBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "image_too_large")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	profile, err := s.social.SetAvatar(ctx, userID, data)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, profile)
}

func (s *Server) deleteAvatar(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "profile-user", userID, 30, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	profile, err := s.social.RemoveAvatar(ctx, userID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, profile)
}

func (s *Server) blockUser(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "block-user", userID, 60, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.Block(ctx, userID, r.PathValue("username")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) unblockUser(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "block-user", userID, 60, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.Unblock(ctx, userID, r.PathValue("username")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) followers(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.Followers(ctx, userID, r.PathValue("username"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) following(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.Following(ctx, userID, r.PathValue("username"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) bookmarkPost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "bookmark-user", userID, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.BookmarkPost(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) unbookmarkPost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "bookmark-user", userID, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.UnbookmarkPost(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) bookmarks(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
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
	page, err := s.social.Bookmarks(ctx, userID, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) createReport(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "report-user", userID, 30, 15*time.Minute) {
		return
	}
	var input struct {
		TargetType string `json:"target_type"`
		TargetID   string `json:"target_id"`
		Reason     string `json:"reason"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.CreateReport(ctx, userID, input.TargetType, input.TargetID, input.Reason); err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{"status": "reported"})
}
