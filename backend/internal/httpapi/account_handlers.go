package httpapi

import (
	"net/http"
	"time"
)

func (s *Server) deleteMe(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "account-delete", userID, 5, 15*time.Minute) {
		return
	}
	var input struct {
		Password string `json:"password"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	if input.Password == "" {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	valid, err := s.auth.VerifyUserPassword(ctx, userID, input.Password)
	if err != nil || !valid {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	if _, err = s.social.DeleteAccount(ctx, userID); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) exportMe(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "account-export", userID, 3, time.Hour) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	export, err := s.social.ExportAccount(ctx, userID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.Header().Set("Content-Disposition", `attachment; filename="zino-export.json"`)
	writeJSON(w, http.StatusOK, export)
}
