package httpapi

import (
	"context"
	"log/slog"
	"net/http"
	"time"

	"social-app/backend/internal/auth"
	"social-app/backend/internal/push"
	"social-app/backend/internal/realtime"
	"social-app/backend/internal/social"
)

// Pinger is the database health check used by /readyz.
type Pinger interface {
	Ping(context.Context) error
}

// Deps is the set of collaborators the HTTP layer needs. Everything is wired
// in cmd/api; this package never reads the environment for wiring.
type Deps struct {
	Logger        *slog.Logger
	DB            Pinger
	Auth          *auth.Service
	Social        *social.Service
	Events        *realtime.Hub
	Push          *push.Client
	Mailer        auth.Mailer
	TrustProxy    bool
	PublicBaseURL string
	AdminToken    string
	Version       string
	Commit        string
}

// Server holds the HTTP handlers and their dependencies.
type Server struct {
	logger     *slog.Logger
	db         Pinger
	auth       *auth.Service
	social     *social.Service
	events     *realtime.Hub
	push       *push.Client
	mailer     auth.Mailer
	trustProxy bool
	publicURL  string
	adminToken string
	version    string
	commit     string
}

func New(deps Deps) *Server {
	return &Server{
		logger:     deps.Logger,
		db:         deps.DB,
		auth:       deps.Auth,
		social:     deps.Social,
		events:     deps.Events,
		push:       deps.Push,
		mailer:     deps.Mailer,
		trustProxy: deps.TrustProxy,
		publicURL:  deps.PublicBaseURL,
		adminToken: deps.AdminToken,
		version:    deps.Version,
		commit:     deps.Commit,
	}
}

// Handler returns the complete HTTP handler: routes wrapped in middleware.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.health)
	mux.HandleFunc("GET /readyz", s.ready)
	mux.HandleFunc("GET /version", s.versionInfo)
	mux.HandleFunc("POST /v1/auth/signup", s.signup)
	mux.HandleFunc("POST /v1/auth/login", s.login)
	mux.HandleFunc("POST /v1/auth/refresh", s.refresh)
	mux.HandleFunc("POST /v1/auth/logout", s.logout)
	mux.HandleFunc("POST /v1/auth/password-reset/request", s.resetRequest)
	mux.HandleFunc("POST /v1/auth/password-reset/complete", s.resetComplete)
	mux.HandleFunc("GET /v1/auth/sessions", s.sessions)
	mux.HandleFunc("DELETE /v1/auth/sessions/{id}", s.revokeSession)
	mux.HandleFunc("POST /v1/auth/logout-all", s.logoutAll)
	mux.HandleFunc("POST /v1/auth/verify-email", s.verifyEmail)
	mux.HandleFunc("GET /v1/me", s.me)
	mux.HandleFunc("PATCH /v1/me", s.updateMe)
	mux.HandleFunc("DELETE /v1/me", s.deleteMe)
	mux.HandleFunc("GET /v1/me/export", s.exportMe)
	mux.HandleFunc("GET /v1/me/notification-prefs", s.getNotificationPrefs)
	mux.HandleFunc("PATCH /v1/me/notification-prefs", s.updateNotificationPrefs)
	mux.HandleFunc("GET /admin", s.adminDashboardPage)
	mux.HandleFunc("GET /v1/admin/overview", s.adminOverview)
	mux.HandleFunc("GET /v1/admin/users", s.adminUsers)
	mux.HandleFunc("POST /v1/admin/users/{id}/verify", s.adminVerifyUser)
	mux.HandleFunc("GET /v1/admin/activity", s.adminActivity)
	mux.HandleFunc("PUT /v1/me/avatar", s.uploadAvatar)
	mux.HandleFunc("DELETE /v1/me/avatar", s.deleteAvatar)
	mux.HandleFunc("GET /v1/feed", s.feed)
	mux.HandleFunc("GET /v1/explore", s.explore)
	mux.HandleFunc("GET /v1/bookmarks", s.bookmarks)
	mux.HandleFunc("POST /v1/posts", s.createPost)
	mux.HandleFunc("PUT /v1/posts/requests/{requestID}", s.createPost)
	mux.HandleFunc("GET /v1/posts/{id}", s.getPost)
	mux.HandleFunc("PATCH /v1/posts/{id}", s.updateCaption)
	mux.HandleFunc("GET /v1/posts/{id}/likes", s.postLikes)
	mux.HandleFunc("GET /v1/posts/{id}/image", s.postImage)
	mux.HandleFunc("GET /v1/posts/{id}/media/{index}", s.postMediaImage)
	mux.HandleFunc("GET /v1/follow-requests", s.followRequests)
	mux.HandleFunc("POST /v1/follow-requests/{id}", s.respondFollowRequest)
	mux.HandleFunc("DELETE /v1/follow-requests/{id}", s.respondFollowRequest)
	mux.HandleFunc("DELETE /v1/posts/{id}", s.deletePost)
	mux.HandleFunc("POST /v1/posts/{id}/like", s.likePost)
	mux.HandleFunc("DELETE /v1/posts/{id}/like", s.unlikePost)
	mux.HandleFunc("POST /v1/posts/{id}/bookmark", s.bookmarkPost)
	mux.HandleFunc("DELETE /v1/posts/{id}/bookmark", s.unbookmarkPost)
	mux.HandleFunc("POST /v1/posts/{id}/share", s.sharePost)
	mux.HandleFunc("DELETE /v1/posts/{id}/share-links", s.revokePostShareLinks)
	mux.HandleFunc("GET /p/{token}", s.sharedPostPage)
	mux.HandleFunc("GET /p/{token}/image", s.sharedPostImage)
	mux.HandleFunc("GET /v1/posts/{id}/comments", s.listComments)
	mux.HandleFunc("POST /v1/posts/{id}/comments", s.createComment)
	mux.HandleFunc("DELETE /v1/comments/{id}", s.deleteComment)
	mux.HandleFunc("PUT /v1/comments/{id}/like", s.likeComment)
	mux.HandleFunc("DELETE /v1/comments/{id}/like", s.unlikeComment)
	mux.HandleFunc("GET /v1/profiles/{username}", s.profile)
	mux.HandleFunc("POST /v1/profiles/{username}/follow", s.follow)
	mux.HandleFunc("DELETE /v1/profiles/{username}/follow", s.unfollow)
	mux.HandleFunc("POST /v1/profiles/{username}/block", s.blockUser)
	mux.HandleFunc("DELETE /v1/profiles/{username}/block", s.unblockUser)
	mux.HandleFunc("GET /v1/profiles/{username}/followers", s.followers)
	mux.HandleFunc("GET /v1/profiles/{username}/following", s.following)
	mux.HandleFunc("GET /v1/profiles/{username}/posts", s.userPosts)
	mux.HandleFunc("POST /v1/reports", s.createReport)
	mux.HandleFunc("GET /v1/search/users", s.searchUsers)
	mux.HandleFunc("GET /v1/suggestions/users", s.suggestUsers)
	mux.HandleFunc("GET /v1/notifications", s.notifications)
	mux.HandleFunc("GET /v1/notifications/unread-count", s.unreadNotificationCount)
	mux.HandleFunc("POST /v1/notifications/read", s.markNotificationsRead)
	mux.HandleFunc("GET /v1/events", s.streamEvents)
	mux.HandleFunc("POST /v1/devices", s.registerDevice)
	mux.HandleFunc("DELETE /v1/devices", s.unregisterDevice)
	mux.HandleFunc("GET /v1/conversations", s.conversations)
	mux.HandleFunc("GET /v1/conversations/unread-count", s.unreadMessages)
	mux.HandleFunc("POST /v1/conversations", s.createConversation)
	mux.HandleFunc("GET /v1/conversations/{id}", s.conversation)
	mux.HandleFunc("GET /v1/conversations/{id}/messages", s.messages)
	mux.HandleFunc("GET /v1/conversations/{id}/search", s.searchConversationMessages)
	mux.HandleFunc("POST /v1/conversations/{id}/messages", s.sendMessage)
	mux.HandleFunc("POST /v1/conversations/{id}/media", s.sendMediaMessage)
	mux.HandleFunc("PUT /v1/conversations/{id}/messages/requests/{requestID}", s.sendMessage)
	mux.HandleFunc("PUT /v1/conversations/{id}/media/requests/{requestID}", s.sendMediaMessage)
	mux.HandleFunc("POST /v1/conversations/{id}/read", s.markConversationRead)
	mux.HandleFunc("POST /v1/conversations/{id}/typing", s.typingIndicator)
	mux.HandleFunc("GET /v1/messages/{id}/media", s.messageMedia)
	mux.HandleFunc("PATCH /v1/messages/{id}", s.editMessage)
	mux.HandleFunc("DELETE /v1/messages/{id}", s.unsendMessage)
	mux.HandleFunc("POST /v1/messages/{id}/forward", s.forwardMessage)
	mux.HandleFunc("PUT /v1/messages/{id}/reaction", s.setMessageReaction)
	mux.HandleFunc("DELETE /v1/messages/{id}/reaction", s.removeMessageReaction)
	mux.HandleFunc("POST /v1/stories", s.createStory)
	mux.HandleFunc("PUT /v1/stories/requests/{requestID}", s.createStory)
	mux.HandleFunc("GET /v1/stories/tray", s.storyTray)
	mux.HandleFunc("GET /v1/users/{id}/stories", s.userStories)
	mux.HandleFunc("GET /v1/stories/{id}/media", s.storyMedia)
	mux.HandleFunc("POST /v1/stories/{id}/view", s.markStoryViewed)
	mux.HandleFunc("POST /v1/stories/{id}/react", s.reactToStory)
	mux.HandleFunc("DELETE /v1/stories/{id}/react", s.removeStoryReaction)
	mux.HandleFunc("GET /v1/stories/{id}/viewers", s.storyViewers)
	mux.HandleFunc("DELETE /v1/stories/{id}", s.deleteStory)
	return securityHeaders(requestLog(recoverPanics(mux, s.logger), s.logger))
}

func (s *Server) health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

func (s *Server) ready(w http.ResponseWriter, r *http.Request) {
	mediaState := "disabled"
	if s.social != nil && s.social.Media != nil {
		mediaState = "configured"
	}
	if s.db == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{
			"status":   "not_ready",
			"database": "unavailable",
			"media":    mediaState,
		})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := s.db.Ping(ctx); err != nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{
			"status":   "not_ready",
			"database": "unavailable",
			"media":    mediaState,
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{
		"status":   "ready",
		"database": "ok",
		"media":    mediaState,
	})
}

func (s *Server) versionInfo(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"name": "social-app-api", "version": s.version, "commit": s.commit})
}
