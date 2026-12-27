package config

import "testing"

var envNames = []string{
	"LISTEN_ADDR", "DATABASE_URL", "MIGRATIONS_DIR", "TRUST_PROXY",
	"PUBLIC_BASE_URL", "ADMIN_TOKEN", "RESEND_API_KEY", "RESEND_FROM",
	"SMTP_FROM", "SMTP_HOST", "SMTP_PORT", "SMTP_USERNAME", "SMTP_PASSWORD",
	"FCM_CREDENTIALS_FILE", "S3_ENDPOINT", "AWS_ENDPOINT_URL_S3",
	"S3_REGION", "AWS_REGION", "S3_BUCKET", "AWS_ACCESS_KEY_ID",
	"AWS_SECRET_ACCESS_KEY",
}

func clearEnv(t *testing.T) {
	t.Helper()
	for _, name := range envNames {
		t.Setenv(name, "")
	}
}

func TestLoadDefaults(t *testing.T) {
	clearEnv(t)
	cfg := Load()
	if cfg.ListenAddr != ":8080" {
		t.Fatalf("ListenAddr = %q, want :8080", cfg.ListenAddr)
	}
	if cfg.TrustProxy {
		t.Fatal("TrustProxy = true, want false")
	}
	if cfg.DatabaseURL != "" || cfg.MigrationsDir != "" || cfg.PublicBaseURL != "" || cfg.AdminToken != "" {
		t.Fatalf("unexpected non-empty defaults: %+v", cfg)
	}
	if cfg.S3Endpoint != "" || cfg.S3Region != "" || cfg.S3Bucket != "" || cfg.AWSAccessKeyID != "" || cfg.AWSSecretAccessKey != "" {
		t.Fatalf("unexpected S3 defaults: %+v", cfg)
	}
	if cfg.FCMCredentialsFile != "" || cfg.ResendAPIKey != "" || cfg.ResendFrom != "" {
		t.Fatalf("unexpected notification defaults: %+v", cfg)
	}
}

func TestLoadReadsAndNormalizesValues(t *testing.T) {
	clearEnv(t)
	t.Setenv("LISTEN_ADDR", "127.0.0.1:9000")
	t.Setenv("DATABASE_URL", "postgres://db/app")
	t.Setenv("MIGRATIONS_DIR", "/srv/migrations")
	t.Setenv("TRUST_PROXY", "1")
	t.Setenv("PUBLIC_BASE_URL", " https://social.example.org/ ")
	t.Setenv("ADMIN_TOKEN", " secret-token ")
	t.Setenv("RESEND_API_KEY", "re_key")
	t.Setenv("RESEND_FROM", "Social <noreply@example.org>")
	t.Setenv("SMTP_FROM", "ignored@example.org")
	t.Setenv("SMTP_HOST", "relay.example.org")
	t.Setenv("SMTP_PORT", "587")
	t.Setenv("SMTP_USERNAME", "user")
	t.Setenv("SMTP_PASSWORD", "pass")
	t.Setenv("FCM_CREDENTIALS_FILE", " /run/secrets/fcm.json ")
	t.Setenv("AWS_ENDPOINT_URL_S3", "https://s3.example.org")
	t.Setenv("AWS_REGION", "auto")
	t.Setenv("S3_BUCKET", "media")
	t.Setenv("AWS_ACCESS_KEY_ID", "key")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "secret")

	cfg := Load()
	if cfg.ListenAddr != "127.0.0.1:9000" || cfg.DatabaseURL != "postgres://db/app" || cfg.MigrationsDir != "/srv/migrations" {
		t.Fatalf("core config mismatch: %+v", cfg)
	}
	if !cfg.TrustProxy {
		t.Fatal("TrustProxy = false, want true")
	}
	if cfg.PublicBaseURL != "https://social.example.org" {
		t.Fatalf("PublicBaseURL = %q", cfg.PublicBaseURL)
	}
	if cfg.AdminToken != "secret-token" {
		t.Fatalf("AdminToken = %q", cfg.AdminToken)
	}
	if cfg.ResendAPIKey != "re_key" || cfg.ResendFrom != "Social <noreply@example.org>" {
		t.Fatalf("resend config mismatch: %+v", cfg)
	}
	if cfg.SMTPHost != "relay.example.org" || cfg.SMTPPort != "587" || cfg.SMTPUsername != "user" || cfg.SMTPPassword != "pass" {
		t.Fatalf("smtp config mismatch: %+v", cfg)
	}
	if cfg.FCMCredentialsFile != "/run/secrets/fcm.json" {
		t.Fatalf("FCMCredentialsFile = %q", cfg.FCMCredentialsFile)
	}
	if cfg.S3Endpoint != "https://s3.example.org" || cfg.S3Region != "auto" || cfg.S3Bucket != "media" || cfg.AWSAccessKeyID != "key" || cfg.AWSSecretAccessKey != "secret" {
		t.Fatalf("s3 config mismatch: %+v", cfg)
	}
}

func TestLoadSMTPFromFallback(t *testing.T) {
	clearEnv(t)
	t.Setenv("SMTP_FROM", "Social <noreply@example.org>")
	cfg := Load()
	if cfg.ResendFrom != "Social <noreply@example.org>" {
		t.Fatalf("ResendFrom = %q, want SMTP_FROM fallback", cfg.ResendFrom)
	}
}

func TestLoadTrustProxyRequiresExactOne(t *testing.T) {
	clearEnv(t)
	t.Setenv("TRUST_PROXY", "true")
	if Load().TrustProxy {
		t.Fatal("TrustProxy = true for TRUST_PROXY=true, want false")
	}
}
