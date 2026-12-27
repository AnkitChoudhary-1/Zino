package httpapi

import (
	"net/http"
	"strings"
	"time"
)

func (s *Server) signup(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil || !s.mailer.Ready() {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	input, ok := decodeCredentials(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "signup-ip", s.clientIP(r), 5, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "signup-account", input.Email, 5, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Signup(ctx, input.Email, input.Password)
	if err != nil {
		// Duplicate and validation failures use a deliberately generic response.
		writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
		return
	}
	if err = s.mailer.SendVerification(input.Email, result.VerificationToken); err != nil {
		s.logger.Error("verification delivery failed")
	}
	writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	input, ok := decodeCredentials(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	accountKey := strings.ToLower(strings.TrimPrefix(strings.TrimSpace(input.Email), "@"))
	if !s.allowAuthBucket(ctx, "login-ip", s.clientIP(r), 20, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "login-account", accountKey, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Login(ctx, input.Email, input.Password, r.UserAgent(), s.clientIP(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"access_token": result.AccessToken, "refresh_token": result.RefreshToken, "access_expires_at": result.AccessExpiresAt, "refresh_expires_at": result.RefreshExpiresAt})
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	if input.RefreshToken == "" {
		writeError(w, http.StatusUnauthorized, "invalid_refresh_token")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "refresh-ip", s.clientIP(r), 600, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "refresh-token", input.RefreshToken, 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Refresh(ctx, input.RefreshToken, r.UserAgent(), s.clientIP(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_refresh_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"access_token": result.AccessToken, "refresh_token": result.RefreshToken, "access_expires_at": result.AccessExpiresAt, "refresh_expires_at": result.RefreshExpiresAt})
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "logout-ip", s.clientIP(r), 120, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.Logout(ctx, input.RefreshToken); err != nil {
		writeError(w, 503, "temporarily_unavailable")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) resetRequest(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil || !s.mailer.Ready() {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		Email string `json:"email"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "reset-ip", s.clientIP(r), 5, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "reset-account", input.Email, 3, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	token, err := s.auth.RequestPasswordReset(ctx, input.Email)
	if err == nil && token != "" {
		if mailErr := s.mailer.SendReset(input.Email, token); mailErr != nil {
			s.logger.Error("reset delivery failed")
		}
	}
	// Always return the same response for valid request shape, including an
	// unknown address and delivery failure, to prevent account enumeration.
	writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
}

func (s *Server) resetComplete(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var raw struct {
		Token    string `json:"token"`
		Password string `json:"password"`
	}
	if !decodeJSON(w, r, &raw) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "reset-complete-ip", s.clientIP(r), 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if raw.Token != "" && !s.allowAuthBucket(ctx, "reset-complete-token", raw.Token, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.ResetPassword(ctx, raw.Token, raw.Password); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_or_expired_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "password_updated"})
}

func (s *Server) sessions(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "sessions-list", userID, 120, 15*time.Minute) {
		return
	}
	items, err := s.auth.Sessions(ctx, userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": items})
}

func (s *Server) revokeSession(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "sessions-revoke", userID, 60, 15*time.Minute) {
		return
	}
	if err = s.auth.RevokeSession(ctx, userID, r.PathValue("id")); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) logoutAll(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "logout-all", userID, 30, 15*time.Minute) {
		return
	}
	if err = s.auth.LogoutAll(ctx, userID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) verifyEmail(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		Token string `json:"token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "verify-ip", s.clientIP(r), 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if input.Token != "" && !s.allowAuthBucket(ctx, "verify-token", input.Token, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.VerifyEmail(ctx, input.Token); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_or_expired_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "verified"})
}
