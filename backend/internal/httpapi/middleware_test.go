package httpapi

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRecoverPanicsReturns500AndLogs(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, nil))
	mux := http.NewServeMux()
	mux.HandleFunc("GET /boom", func(http.ResponseWriter, *http.Request) {
		panic("handler exploded")
	})
	handler := requestLog(recoverPanics(mux, logger), logger)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/boom", nil))

	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusInternalServerError)
	}
	if body := rec.Body.String(); !strings.Contains(body, `"error":"server_error"`) {
		t.Fatalf("body = %q, want server_error", body)
	}
	output := logs.String()
	if !strings.Contains(output, `"panic recovered"`) || !strings.Contains(output, `"route":"GET /boom"`) {
		t.Fatalf("panic not logged with route: %s", output)
	}
	if !strings.Contains(output, `"status":500`) {
		t.Fatalf("request log did not record 500: %s", output)
	}
}
