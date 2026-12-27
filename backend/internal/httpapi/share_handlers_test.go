package httpapi

import (
	"crypto/tls"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestPublicBaseURL(t *testing.T) {
	s := &Server{trustProxy: true}
	req := httptest.NewRequest(http.MethodGet, "/v1/posts/1/share", nil)
	req.Host = "api.example.com"
	req.Header.Set("X-Forwarded-Proto", "https, http")
	if got := s.publicBaseURL(req); got != "https://api.example.com" {
		t.Fatalf("publicBaseURL() with proxy = %q", got)
	}

	direct := &Server{trustProxy: false}
	plainReq := httptest.NewRequest(http.MethodGet, "/v1/posts/1/share", nil)
	plainReq.Host = "127.0.0.1:8080"
	if got := direct.publicBaseURL(plainReq); got != "http://127.0.0.1:8080" {
		t.Fatalf("publicBaseURL() plain = %q", got)
	}

	tlsReq := httptest.NewRequest(http.MethodGet, "/v1/posts/1/share", nil)
	tlsReq.Host = "secure.example.com"
	tlsReq.TLS = &tls.ConnectionState{}
	if got := direct.publicBaseURL(tlsReq); got != "https://secure.example.com" {
		t.Fatalf("publicBaseURL() tls = %q", got)
	}

	s.publicURL = "https://social.example.org"
	if got := s.publicBaseURL(req); got != "https://social.example.org" {
		t.Fatalf("publicBaseURL() configured override = %q", got)
	}
}
